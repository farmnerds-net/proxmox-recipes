# shellcheck shell=bash
#
# install/speaches.sh - speaches, an OpenAI-compatible speech server.
#
# Runs inside the container, sourced by misc/install.func. Follows speaches'
# official documentation:
#
#   Install:  https://speaches.ai/installation/ ("Python (requires uv
#             package manager)": git clone, uv venv, uv sync, then uvicorn
#             --factory speaches.main:create_app)
#   Settings: https://speaches.ai/configuration/ (environment variables)
#   Models:   https://speaches.ai/usage/model-discovery/ (download with
#             POST /v1/models/<id>; short names in model_aliases.json)
#   uv:       https://docs.astral.sh/uv/getting-started/installation/
#             (the standalone installer). uv also provides Python 3.12, which
#             speaches requires and Debian does not have.
#
# Debian 12, not 13: speaches 0.8.3 pins ctranslate2 4.5.0, whose library asks
# for an executable stack. Debian 13's glibc refuses to load it ("cannot
# enable executable stack as shared object requires").
#
# Versions: the newest vX.Y.Z tag. GitHub's "latest release" can be a release
# candidate for speaches, so it is not used.

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="8000/tcp (web UI and API)"
  APP_CONFIG="/etc/speaches/ (speaches.env, model_aliases.json); models in /var/lib/speaches"
}

SP_REPO="https://github.com/speaches-ai/speaches.git"
SP_USER="speaches"
SP_HOME="/var/lib/speaches"
SP_SRC="/opt/speaches"
SP_VENV="${SP_SRC}/.venv"
SP_VENV_OLD="${SP_SRC}/.venv.previous"   # exists only while an update runs
SP_UV_CACHE="${SP_HOME}/uv-cache"
SP_ETC="/etc/speaches"
SP_ENV="${SP_ETC}/speaches.env"
SP_MARK="${SP_ETC}/.updating-from"       # the old tag, while an update runs
SP_ALIASES="${SP_ETC}/model_aliases.json"
SP_UNIT="/etc/systemd/system/speaches.service"
SP_PORT=8000
SP_STT_MODEL="Systran/faster-whisper-small"
SP_TTS_MODEL="speaches-ai/Kokoro-82M-v1.0-ONNX"

app_install() {
  local tag
  step "Installing packages"
  apt_quiet install --no-install-recommends git
  sp_install_uv
  sp_ensure_user
  tag=$(sp_latest_tag)
  step "Downloading speaches ${tag}"
  sp_run git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$tag" "$SP_REPO" "$SP_SRC"
  sp_write_config
  sp_build || fail "Could not install speaches' Python packages."
  sp_write_unit
  step "Starting speaches"
  systemctl enable speaches >/dev/null 2>&1
  systemctl restart speaches
  sp_wait_ready || {
    journalctl -u speaches -n 30 --no-pager >&2 || true
    fail "speaches did not answer on port $(sp_port); see: journalctl -u speaches"
  }
  sp_download_model "$SP_STT_MODEL"
  sp_download_model "$SP_TTS_MODEL"
}

app_update() {
  local old new
  if [[ -s "$SP_MARK" ]]; then
    old=$(<"$SP_MARK")
    [[ "$old" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "${SP_MARK} does not hold a version: ${old}"
    warn "The last update was interrupted; starting again from ${old}."
    sp_go_back "$old" || fail "Could not go back to ${old}; see: journalctl -u speaches"
  fi
  old=$(app_version) || fail "Cannot read the installed version in ${SP_SRC}; nothing was changed."
  new=$(sp_latest_tag)
  if [[ "$new" == "$old" ]]; then
    msg "speaches ${old} is already the latest release."
    return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$new" "$old" | sort -V | head -n 1)" == "$new" ]]; then
    fail "The newest release (${new}) is older than the installed ${old}; not downgrading."
  fi
  step "Updating speaches ${old} -> ${new}"
  sp_run git fetch --quiet --depth 1 origin "refs/tags/${new}:refs/tags/${new}" ||
    fail "Could not download speaches ${new}; nothing was changed."
  sp_install_uv
  if sp_switch_to "$new" "$old"; then
    rm -f "$SP_MARK"
    rm -rf "$SP_VENV_OLD"
    msg "speaches is now ${new}. Your settings and models were not changed."
    return 0
  fi
  journalctl -u speaches -n 30 --no-pager >&2 || true
  warn "speaches ${new} does not work here; going back to ${old}."
  sp_go_back "$old" || fail "Going back failed too; see: journalctl -u speaches"
  fail "speaches was not updated; ${old} is running again."
}

app_web() {
  printf 'http %s /\n' "$(sp_port)"
}

app_version() {
  sp_run git describe --tags --exact-match HEAD
}

# ---- helpers ----------------------------------------------------------------

sp_run() {   # run a command as the service user, in the program folder
  ( if [[ -d "$SP_SRC" ]]; then cd "$SP_SRC"; else cd "$SP_HOME"; fi &&
    exec runuser -u "$SP_USER" -- env HOME="$SP_HOME" LANG=C.UTF-8 LC_ALL=C.UTF-8 \
      GIT_TERMINAL_PROMPT=0 UV_NO_PROGRESS=1 "$@" )
}

sp_install_uv() {
  local tmp
  step "Installing uv"
  tmp=$(mktemp)
  curl -fsSL --retry 2 --max-time 60 -o "$tmp" https://astral.sh/uv/install.sh ||
    fail "Could not download uv's installer."
  UV_INSTALL_DIR=/usr/local/bin UV_NO_MODIFY_PATH=1 sh "$tmp" --quiet ||
    fail "uv's installer failed."
  rm -f "$tmp"
}

sp_ensure_user() {
  if ! getent passwd "$SP_USER" >/dev/null; then
    useradd --system --user-group --home-dir "$SP_HOME" --no-create-home \
      --shell /usr/sbin/nologin "$SP_USER"
  fi
  install -d -o "$SP_USER" -g "$SP_USER" -m 0750 "$SP_HOME"
  install -d -o "$SP_USER" -g "$SP_USER" -m 0755 "$SP_SRC"
}

sp_latest_tag() {
  local tag
  tag=$(git ls-remote --tags --refs "$SP_REPO" |
    sed -n 's|.*refs/tags/\(v[0-9]*\.[0-9]*\.[0-9]*\)$|\1|p' | sort -V | tail -n 1) ||
    fail "Could not reach ${SP_REPO} to find the newest version."
  [[ -n "$tag" ]] || fail "Found no release in ${SP_REPO}."
  printf '%s' "$tag"
}

# The exact package versions of the release (uv.lock), without the tools for
# developing speaches. The web UI is an optional extra up to 0.8 and always
# included after that. A download can stall without failing, so there is a
# time limit and a second try, which keeps what the first one downloaded. The
# download cache is large and is removed afterwards.
# Steps are chained: this runs as a condition, where 'set -e' is off.
sp_build() {
  local extra=() try
  if grep -q '^ui = \[' "${SP_SRC}/pyproject.toml"; then extra=(--extra ui); fi
  step "Installing Python and speaches' packages (a large download)"
  for try in 1 2; do
    if sp_uv python install --quiet 3.12 &&
      sp_uv venv --quiet --clear --python 3.12 &&
      sp_uv sync --quiet --frozen --no-dev "${extra[@]}"; then
      rm -rf "$SP_UV_CACHE"
      return 0
    fi
    if (( try == 1 )); then warn "That did not work; trying once more."; fi
  done
  rm -rf "$SP_UV_CACHE"
  return 1
}

sp_uv() {
  sp_run env UV_CACHE_DIR="$SP_UV_CACHE" timeout 600 uv "$@"
}

# The old Python packages are set aside until the new version answers, so
# going back needs no download.
sp_switch_to() {   # <new tag> <old tag>
  rm -rf "$SP_VENV_OLD"
  systemctl stop speaches &&
    printf '%s\n' "$2" >"$SP_MARK" &&
    mv "$SP_VENV" "$SP_VENV_OLD" &&
    sp_checkout "$1" &&
    sp_build &&
    sp_write_unit &&
    systemctl start speaches &&
    sp_wait_ready
}

# Also right after an update that stopped before the old packages were moved.
sp_go_back() {   # <old tag>
  systemctl stop speaches &&
    sp_checkout "$1" || return 1
  if [[ -d "$SP_VENV_OLD" ]]; then
    rm -rf "$SP_VENV" && mv "$SP_VENV_OLD" "$SP_VENV" || return 1
  fi
  systemctl start speaches &&
    sp_wait_ready &&
    rm -f "$SP_MARK"
}

sp_checkout() {   # <tag>
  sp_run git -c advice.detachedHead=false checkout --quiet --force "$1" &&
    sp_link_aliases
}

# speaches only reads model_aliases.json from its program folder. The real
# file lives in /etc/speaches, so updates don't overwrite it.
sp_link_aliases() {
  sp_run ln -sfn "$SP_ALIASES" "${SP_SRC}/model_aliases.json"
}

# speaches.env can hold an API key: only root and the service user read it.
sp_write_config() {
  step "Writing ${SP_ETC}"
  install -d -m 0755 "$SP_ETC"
  if [[ ! -e "$SP_ENV" ]]; then
    install -o root -g "$SP_USER" -m 0640 /dev/null "$SP_ENV"
    cat >"$SP_ENV" <<'CONF'
# Settings for speaches: https://speaches.ai/configuration/
# After a change: systemctl restart speaches

UVICORN_HOST=0.0.0.0
UVICORN_PORT=8000
LOG_LEVEL=info

# Ask for this key on API requests (Authorization: Bearer <key>).
# The web UI stays open without it, so turn that off too.
#API_KEY=
#ENABLE_UI=false

# Whisper on the CPU, with 8-bit numbers: faster and half the memory.
WHISPER__INFERENCE_DEVICE=cpu
WHISPER__COMPUTE_TYPE=int8

# No usage statistics to Hugging Face or Gradio.
HF_HUB_DISABLE_TELEMETRY=1
GRADIO_ANALYTICS_ENABLED=False
CONF
  fi
  if [[ ! -e "$SP_ALIASES" ]]; then
    cat >"$SP_ALIASES" <<CONF
{
    "tts-1": "${SP_TTS_MODEL}",
    "tts-1-hd": "${SP_TTS_MODEL}",
    "whisper-1": "${SP_STT_MODEL}"
}
CONF
  fi
  sp_link_aliases
}

sp_write_unit() {
  cat >"$SP_UNIT" <<UNIT
# Written by proxmox-recipes; every update writes it again. Settings are in
# ${SP_ENV}. For anything else, use a drop-in: systemctl edit speaches
[Unit]
Description=speaches (speech to text and text to speech)
Documentation=https://speaches.ai/
After=network-online.target
Wants=network-online.target

[Service]
User=${SP_USER}
Group=${SP_USER}
WorkingDirectory=${SP_SRC}
Environment=HOME=${SP_HOME}
EnvironmentFile=${SP_ENV}
ExecStart=${SP_VENV}/bin/uvicorn --factory speaches.main:create_app
Restart=on-failure
RestartSec=5
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
}

# The port in the live settings, so a changed one is followed.
sp_port() {
  local port
  port=$(sed -n 's/^UVICORN_PORT=\([0-9]\{1,5\}\) *$/\1/p' "$SP_ENV" 2>/dev/null | tail -n 1)
  printf '%s' "${port:-$SP_PORT}"
}

# With an API key set, some versions want it for /health too: being asked for
# a key also means it is up.
sp_wait_ready() {
  local i port code first now
  port=$(sp_port)
  first=$(systemctl show -p NRestarts --value speaches)
  step "Waiting for speaches on port ${port}"
  for (( i = 0; i < 120; i++ )); do
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:${port}/health") || true
    case "$code" in 200|401|403) return 0 ;; esac
    now=$(systemctl show -p NRestarts --value speaches)
    if (( now - first >= 2 )); then return 1; fi   # it keeps crashing
    sleep 1
  done
  return 1
}

# speaches still works without the model, so a failed download only warns.
sp_download_model() {   # <model id>
  step "Downloading the model $1"
  curl -fsS -o /dev/null --max-time 1800 -X POST "http://127.0.0.1:$(sp_port)/v1/models/$1" ||
    warn "Could not download $1. Try again later: curl -X POST http://127.0.0.1:$(sp_port)/v1/models/$1"
}
