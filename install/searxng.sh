# shellcheck shell=bash
#
# install/searxng.sh - SearXNG, a privacy-respecting metasearch engine.
#
# Runs inside the container, sourced by misc/install.func. Follows SearXNG's
# official documentation:
#
#   Install:  https://docs.searxng.org/admin/installation-searxng.html
#             ("Step by step installation": the distro packages, a searxng
#             system user in /usr/local/searxng, a git clone, a virtualenv
#             with 'pip install -e .', and /etc/searxng/settings.yml from
#             upstream's template with its own secret key). These are the
#             steps of upstream's 'utils/searxng.sh install all', which can't
#             be used itself because it stops for key presses and questions.
#   Service:  https://docs.searxng.org/admin/installation-uwsgi.html
#             (Debian's uwsgi service with upstream's searxng.ini, the
#             variant that serves HTTP itself, so no web server is needed)
#   Valkey:   https://docs.searxng.org/admin/settings/settings_valkey.html
#             (Debian's valkey-server, used by the limiter)
#   Update:   https://docs.searxng.org/admin/update-searxng.html
#             (fetch, reset to origin/master, 'pip install -U'). SearXNG is a
#             rolling release: every commit on master is a release and there
#             are no version tags to pin.

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="8888/tcp (web UI), 6379 on 127.0.0.1 only (Valkey)"
  APP_CONFIG="/etc/searxng/settings.yml"
}

SX_REPO="https://github.com/searxng/searxng"
SX_BRANCH="master"
SX_USER="searxng"
SX_HOME="/usr/local/searxng"
SX_SRC="${SX_HOME}/searxng-src"
SX_VENV="${SX_HOME}/searx-pyenv"
SX_SETTINGS="/etc/searxng/settings.yml"
SX_INI="/etc/uwsgi/apps-available/searxng.ini"
SX_INI_ENABLED="/etc/uwsgi/apps-enabled/searxng.ini"
SX_PORT=8888

app_install() {
  step "Installing SearXNG's packages"
  apt_quiet install --no-install-recommends \
    python3-dev python3-babel python3-venv python-is-python3 \
    uwsgi uwsgi-plugin-python3 \
    git build-essential libxslt1-dev zlib1g-dev libffi-dev libssl-dev \
    openssl valkey-server
  sx_setup_valkey
  sx_ensure_user
  step "Downloading SearXNG"
  # Only the newest commit: the full history is large and nothing uses it.
  sx_run git clone --quiet --depth 1 --branch "$SX_BRANCH" "$SX_REPO" "$SX_SRC"
  step "Installing SearXNG's Python packages"
  sx_run python3 -m venv "$SX_VENV"
  sx_pip_install || fail "Could not install SearXNG's Python packages."
  sx_write_settings
  sx_write_ini
  step "Starting SearXNG"
  systemctl enable uwsgi >/dev/null 2>&1
  sx_restart || fail "uWSGI did not start; see /var/log/uwsgi/app/searxng.log"
  sx_wait_ready || fail "SearXNG did not answer on port $(sx_port); see /var/log/uwsgi/app/searxng.log"
}

app_update() {
  local old new
  old=$(sx_run git rev-parse HEAD) || fail "Cannot read the installed version in ${SX_SRC}; nothing was changed."
  step "Looking for a newer SearXNG"
  sx_run git fetch --quiet --depth 1 origin "$SX_BRANCH" ||
    fail "Could not reach ${SX_REPO}; nothing was changed."
  new=$(sx_run git rev-parse FETCH_HEAD)
  if [[ "$new" == "$old" ]]; then
    msg "SearXNG $(app_version) is already the latest."
    return 0
  fi

  step "Updating SearXNG $(app_version)"
  if sx_switch_to "$new"; then
    msg "SearXNG is now $(app_version). Your settings were not changed."
    return 0
  fi
  tail -n 30 /var/log/uwsgi/app/searxng.log >&2 || true
  warn "The new version does not work here; going back to the old one."
  sx_switch_to "$old" ||
    fail "Going back failed too; see /var/log/uwsgi/app/searxng.log"
  fail "SearXNG was not updated; $(app_version) is running again."
}

app_web() {
  printf 'http %s /\n' "$(sx_port)"
}

# The same version SearXNG shows in its footer: commit date + short hash.
app_version() {
  sx_run git show -s --date=format:%Y.%-m.%-d --format=%cd+%h HEAD
}

# ---- helpers ----------------------------------------------------------------

sx_run() {   # run a command as the service user, from a folder it can read
  ( cd "$SX_HOME" && if [[ -d "$SX_SRC" ]]; then cd "$SX_SRC"; fi &&
    exec runuser -u "$SX_USER" -- env HOME="$SX_HOME" LANG=C.UTF-8 LC_ALL=C.UTF-8 \
      GIT_TERMINAL_PROMPT=0 PIP_DISABLE_PIP_VERSION_CHECK=1 "$@" )
}

# Upstream's list: SearXNG's setup.py imports some of its dependencies, so
# they come first and the build is not isolated from them.
sx_pip_install() {
  sx_run "${SX_VENV}/bin/pip" install --quiet -U \
    pip setuptools wheel pyyaml msgspec typing-extensions pybind11 &&
    sx_run "${SX_VENV}/bin/pip" install --quiet -U --use-pep517 --no-build-isolation -e "$SX_SRC"
}

# Every step is chained: this runs as a condition, where 'set -e' is off.
sx_switch_to() {   # <commit>
  sx_run git reset --quiet --hard "$1" &&
    sx_pip_install &&
    sx_restart &&
    sx_wait_ready
}

sx_ensure_user() {
  if ! getent passwd "$SX_USER" >/dev/null; then
    useradd --system --user-group --shell /bin/bash --home-dir "$SX_HOME" \
      --comment 'Privacy-respecting metasearch engine' "$SX_USER"
  fi
  install -d -o "$SX_USER" -g "$SX_USER" -m 0755 "$SX_HOME"
}

# Upstream comments out PrivateUsers=true in the packaged unit, because it
# does not work in a container. A drop-in does the same and survives package
# upgrades.
sx_setup_valkey() {
  step "Setting up Valkey"
  install -d -m 0755 /etc/systemd/system/valkey-server.service.d
  cat >/etc/systemd/system/valkey-server.service.d/container.conf <<'CONF'
# Written by proxmox-recipes: PrivateUsers does not work in a container.
[Service]
PrivateUsers=false
CONF
  systemctl daemon-reload
  systemctl enable valkey-server >/dev/null 2>&1
  systemctl restart valkey-server ||
    fail "Valkey did not start; see: journalctl -u valkey-server -n 50"
}

# The file holds the secret key: only root and the service user read it.
sx_write_settings() {
  step "Writing ${SX_SETTINGS}"
  install -d -m 0755 "${SX_SETTINGS%/*}"
  if [[ -e "$SX_SETTINGS" ]]; then return 0; fi
  install -o root -g "$SX_USER" -m 0640 \
    "${SX_SRC}/utils/templates/etc/searxng/settings.yml" "$SX_SETTINGS"
  sed -i "s/ultrasecretkey/$(openssl rand -hex 32)/" "$SX_SETTINGS"
  if grep -q ultrasecretkey "$SX_SETTINGS"; then
    fail "Could not set the secret key in ${SX_SETTINGS}."
  fi
}

# Upstream's template, with the variables its install script fills in.
# The patterns are the template's own literal ${...} text.
# shellcheck disable=SC2016
sx_write_ini() {
  step "Writing ${SX_INI}"
  sed \
    -e 's|${SERVICE_USER}|'"$SX_USER"'|g' \
    -e 's|${SERVICE_GROUP}|'"$SX_USER"'|g' \
    -e 's|${SEARXNG_SRC}|'"$SX_SRC"'|g' \
    -e 's|${SEARXNG_PYENV}|'"$SX_VENV"'|g' \
    -e 's|${SEARXNG_SETTINGS_PATH}|'"$SX_SETTINGS"'|g' \
    -e 's|${SEARXNG_INTERNAL_HTTP}|0.0.0.0:'"$SX_PORT"'|g' \
    -e 's|${UWSGI_WORKERS:-\([^}]*\)}|\1|g' \
    -e 's|${UWSGI_THREADS:-\([^}]*\)}|\1|g' \
    "${SX_SRC}/utils/templates/etc/uwsgi/apps-available/searxng.ini" >"$SX_INI"
  if grep -qF '${' "$SX_INI"; then
    fail "SearXNG's uWSGI template has a variable this recipe does not know: $(grep -F -m1 '${' "$SX_INI")"
  fi
  ln -sfn "$SX_INI" "$SX_INI_ENABLED"
}

sx_restart() {
  service uwsgi restart searxng
}

# The port in the live uWSGI config, so a changed one is followed.
sx_port() {
  local port
  port=$(sed -n 's/^http *= *.*:\([0-9]\{1,5\}\) *$/\1/p' "$SX_INI" 2>/dev/null | head -n 1)
  printf '%s' "${port:-$SX_PORT}"
}

sx_wait_ready() {
  local i port
  port=$(sx_port)
  step "Waiting for SearXNG on port ${port}"
  for (( i = 0; i < 60; i++ )); do
    if [[ "$(curl -fs --max-time 5 "http://127.0.0.1:${port}/healthz")" == OK ]]; then
      return 0
    fi
    sleep 1
  done
  return 1
}
