# shellcheck shell=bash
#
# install/hermes-agent.sh - Hermes Agent by Nous Research.
#
# Runs inside the container, sourced by misc/install.func. Follows Hermes'
# own documentation:
#
#   Install:  https://hermes-agent.nousresearch.com/docs/getting-started/installation
#             (the official install.sh, run as a dedicated service user: the
#             "Non-Sudo / System Service User Installs" section. Without it
#             the installer would put everything in root's home. Nothing
#             from the installer is piped to a root shell.)
#   Gateway:  https://hermes-agent.nousresearch.com/docs/user-guide/messaging
#             ('hermes gateway install --system --run-as-user <user>' is the
#             boot-time system service that runs as that user)
#   Webapp:   https://hermes-agent.nousresearch.com/docs/user-guide/configuration
#             (the gateway serves the browser Webapp on webapp.port, default
#             9120; a bind past loopback requires a sign-in provider, here the
#             bundled username/password one, set with 'hermes webapp password')
#   Update:   https://hermes-agent.nousresearch.com/docs/getting-started/updating
#             ('hermes update' follows the stable channel)
#
# Telemetry: Hermes' shared metrics are opt-in and Hermes asks on first
# interactive use. The recipe records "No thanks" up front, the same answer
# 'hermes setup telemetry' writes, so nothing is collected or sent.

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="9120/tcp (Webapp, sign-in required)"
  APP_CONFIG="/home/hermes/.hermes/ (config.yaml, .env, sessions, skills); /home/hermes/.hermes/hermes-agent/ (program); /root/hermes-webapp-login (Webapp sign-in)"
}

HM_USER="hermes"
HM_HOME="/home/hermes"
HM_BIN="${HM_HOME}/.local/bin/hermes"
HM_LOGIN_FILE="/root/hermes-webapp-login"
HM_PORT=9120
HM_INSTALLER_URL="https://hermes-agent.nousresearch.com/install.sh"

app_install() {
  hm_packages
  hm_ensure_user
  hm_run_installer
  hm_configure
  hm_build_webapp
  hm_install_service
  hm_wait_ready
}

app_update() {
  local before after
  [[ -x "$HM_BIN" ]] || fail "Hermes is not installed at ${HM_BIN}."
  before=$(app_version) || before="unknown"
  step "Updating Hermes (stable channel)"
  hm_run hermes update || fail "'hermes update' failed; see its output above."
  after=$(app_version) || after="unknown"
  if [[ "$before" == "$after" ]]; then
    msg "Hermes ${after} is already the latest release."
  else
    msg "Hermes ${before} -> ${after}"
  fi
  systemctl restart hermes-gateway
  hm_wait_ready
}

app_web() {
  printf 'http %s /\n' "$HM_PORT"
}

app_version() {
  local out
  [[ -x "$HM_BIN" ]] || return 1
  out=$(hm_run hermes --version 2>/dev/null | head -n1) || return 1
  [[ -n "$out" ]] || return 1
  printf '%s' "${out//$'\n'/ }"
}

# ---- helpers ----------------------------------------------------------------

# Run a command as the hermes user with a clean login-like environment.
hm_run() {
  runuser -u "$HM_USER" -- env "HOME=${HM_HOME}" "HERMES_HOME=${HM_HOME}/.hermes" \
    "PATH=${HM_HOME}/.local/bin:/usr/local/bin:/usr/bin:/bin" "$@"
}

# The installer needs git, curl, tar and a SHA-256 tool, and the managed
# Node.js links libatomic, which minimal Debian does not ship. Upstream says
# the administrator supplies system libraries; the installer itself adds none.
hm_packages() {
  step "Installing the packages Hermes' installer needs"
  apt_quiet install -y git curl tar xz-utils ca-certificates openssl libatomic1 >/dev/null
}

hm_ensure_user() {
  if ! getent passwd "$HM_USER" >/dev/null; then
    useradd --create-home --home-dir "$HM_HOME" --user-group --shell /bin/bash "$HM_USER"
  fi
}

hm_run_installer() {
  local tmp
  step "Running Hermes' official installer as the ${HM_USER} user (this takes several minutes)"
  tmp=$(mktemp -d)
  chmod 0755 "$tmp"
  curl -fsSL --retry 3 --max-time 120 -o "${tmp}/install.sh" "$HM_INSTALLER_URL" ||
    fail "Could not download ${HM_INSTALLER_URL}"
  chmod 0644 "${tmp}/install.sh"
  # --non-interactive: no setup wizard (no model or keys are asked for here).
  # --no-gateway-service: the system service is installed below, as root.
  # The browser and computer-use tools are left out; upstream documents
  # 'hermes pm install chromium' to add them later.
  #
  # The installer's own downloads have no time limit, so one stalled
  # connection to GitHub would hang the build for good. Each attempt gets a
  # time limit and the installer is run again: it reuses what it already
  # fetched, as an interrupted install of upstream's does.
  local attempt ok=no
  for attempt in 1 2 3; do
    if timeout --foreground 1200 runuser -u "$HM_USER" -- env "HOME=${HM_HOME}" \
        "HERMES_HOME=${HM_HOME}/.hermes" "PATH=${HM_HOME}/.local/bin:/usr/local/bin:/usr/bin:/bin" \
        bash "${tmp}/install.sh" --non-interactive --no-gateway-service \
        --skip-browser --skip-computer-use; then
      ok=yes
      break
    fi
    warn "Hermes' installer did not finish (attempt ${attempt} of 3)."
    sleep 5
  done
  rm -rf "$tmp"
  [[ "$ok" == yes ]] ||
    fail "Hermes' installer failed. Its log is ${HM_HOME}/.hermes/logs/install.log"
  [[ -x "$HM_BIN" ]] || fail "The installer finished but ${HM_BIN} is missing."
}

hm_configure() {
  local pw
  step "Configuring Hermes"
  # Shared metrics: the answer 'No thanks' (collect off, send off). Hermes
  # counts a key written by hand as an answer, so it will not ask again.
  hm_run hermes config set telemetry.shared_metrics.enabled false >/dev/null
  hm_run hermes config set telemetry.shared_metrics.send false >/dev/null
  # The Webapp, on all interfaces. Hermes refuses that without sign-in below.
  hm_run hermes config set webapp.enabled true >/dev/null
  hm_run hermes config set webapp.host 0.0.0.0 >/dev/null
  hm_run hermes config set webapp.port "$HM_PORT" >/dev/null

  # A generated password, read by Hermes from stdin (never from a command
  # line), kept only as a hash in config.yaml. A copy is saved for the owner.
  pw=$(openssl rand -hex 12)
  printf '%s\n' "$pw" | hm_run hermes webapp password --username admin --password-stdin >/dev/null ||
    fail "Could not set the Webapp password."
  umask 077
  printf 'Hermes Webapp sign-in\nuser:     admin\npassword: %s\n\nChange it: runuser -l %s -c "hermes webapp password"\n' \
    "$pw" "$HM_USER" >"$HM_LOGIN_FILE"
  chmod 0600 "$HM_LOGIN_FILE"
}

hm_build_webapp() {
  step "Building the Webapp (this takes a few minutes and needs about 5 GB of RAM)"
  # The gateway serves the Webapp only once its bundle is built, and answers
  # "The Webapp is not built" otherwise. Hermes builds it on first use; doing
  # it here, before the service starts, means the sign-in page is a working
  # page. The build is a Vite run that peaks near 4.6 GB: at 4 GB it was
  # killed for lack of memory.
  timeout --foreground 1800 runuser -u "$HM_USER" -- env "HOME=${HM_HOME}" \
      "HERMES_HOME=${HM_HOME}/.hermes" "PATH=${HM_HOME}/.local/bin:/usr/local/bin:/usr/bin:/bin" \
      "$HM_BIN" webapp --build-only ||
    fail "Building the Hermes Webapp failed (usually out of memory). Run it again for the error: runuser -l ${HM_USER} -c 'hermes webapp --build-only'"
  [[ -f "${HM_HOME}/.hermes/hermes-agent/apps/desktop/dist-webapp/index.html" ]] ||
    fail "The Webapp build finished but its index.html is missing."
}

hm_install_service() {
  step "Installing the hermes-gateway system service"
  # Upstream's documented form is 'sudo hermes gateway install --system',
  # run by the service user. Hermes then treats root as only doing the
  # privileged part and takes the account and data folder from SUDO_USER.
  # Run from root's own shell, it would instead try to prepare the checkout
  # as root and refuse because the hermes user owns it. This gives it the
  # same environment sudo would, without adding sudo to the container.
  SUDO_USER="$HM_USER" SUDO_UID="$(id -u "$HM_USER")" HERMES_HOME="${HM_HOME}/.hermes" \
    "$HM_BIN" gateway install --system --run-as-user "$HM_USER" ||
    fail "'hermes gateway install --system' failed."
  systemctl daemon-reload
  systemctl enable --now hermes-gateway >/dev/null 2>&1 ||
    fail "The hermes-gateway service did not start; see: journalctl -u hermes-gateway -n 50"
}

hm_wait_ready() {
  local i code
  step "Waiting for the Webapp on port ${HM_PORT}"
  for (( i = 0; i < 180; i++ )); do
    # The sign-in page answers even when the bundle is missing, so the
    # signed-out front door (302 to /login) is not proof; /login must be 200
    # and the bundle must be on disk.
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:${HM_PORT}/login" || true)
    if [[ "$code" == 200 && -f "${HM_HOME}/.hermes/hermes-agent/apps/desktop/dist-webapp/index.html" ]]; then
      return 0
    fi
    sleep 1
  done
  journalctl -u hermes-gateway -n 30 --no-pager >&2 || true
  fail "The Hermes Webapp did not answer within 3 minutes."
}
