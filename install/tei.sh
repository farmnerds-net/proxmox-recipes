# shellcheck shell=bash
#
# install/tei.sh - Text Embeddings Inference (TEI), an embedding and
# reranking server.
#
# Runs inside the container, sourced by misc/install.func. Follows TEI's
# official documentation:
#
#   Install:  https://github.com/huggingface/text-embeddings-inference#cpu
#             (rustup, a clone of the repository, then 'cargo install --path
#             router -F ort', the ONNX build upstream recommends for x86; the
#             default 'candle' backend runs models without ONNX files)
#   Models:   https://huggingface.co/docs/text-embeddings-inference/supported_models
#   Options:  https://huggingface.co/docs/text-embeddings-inference/cli_arguments
#             (each one is also an environment variable)
#
# One TEI process serves one model, so there are two services from one unit
# template: tei@embed and tei@rerank.

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="8080/tcp (embeddings), 8081/tcp (reranking)"
  APP_CONFIG="/etc/tei/ (tei.env has the API key, embed.env and rerank.env the models)"
}

TEI_REPO="https://github.com/huggingface/text-embeddings-inference"
TEI_DIR="/opt/tei"
TEI_BIN="${TEI_DIR}/text-embeddings-router"
TEI_ETC="/etc/tei"
TEI_DATA="/var/lib/tei"
TEI_USER="tei"
TEI_UNIT="/etc/systemd/system/tei@.service"

app_install() {
  local ver
  ver=$(tei_latest)
  install -d -m 0755 "$TEI_DIR"
  tei_build "$ver" || fail "Could not build TEI ${ver}."
  tei_place "$ver"
  if ! getent passwd "$TEI_USER" >/dev/null; then
    useradd --system --user-group --no-create-home --home-dir "$TEI_DATA" \
      --shell /usr/sbin/nologin "$TEI_USER"
  fi
  tei_write_env
  tei_write_unit
  systemctl daemon-reload
  systemctl enable tei@embed tei@rerank >/dev/null 2>&1
  step "Starting TEI (the first start downloads the models)"
  tei_restart || {
    journalctl -u 'tei@*' -n 30 --no-pager >&2 || true
    fail "TEI did not start; see: journalctl -u 'tei@*' -n 50"
  }
}

app_update() {
  local new cur
  cur=$(app_version) || fail "Cannot read the installed version from ${TEI_DIR}/version, so nothing was changed."
  new=$(tei_latest)
  if [[ "$new" == "$cur" ]]; then
    msg "TEI ${cur} is already the latest release."
    return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$new" "$cur" | sort -V | head -n 1)" == "$new" ]]; then
    fail "The newest release (${new}) is older than the installed ${cur}; not downgrading."
  fi

  tei_build "$new" || fail "Could not build TEI ${new}; ${cur} is still running, unchanged."
  step "Switching TEI ${cur} -> ${new}"
  cp -p "$TEI_BIN" "${TEI_BIN}.previous"
  tei_place "$new"
  tei_write_unit
  systemctl daemon-reload
  if tei_restart; then
    msg "TEI is now ${new}. Your settings were not changed."
    return 0
  fi
  journalctl -u 'tei@*' -n 30 --no-pager >&2 || true
  warn "TEI ${new} does not work here; going back to ${cur}."
  mv -f "${TEI_BIN}.previous" "$TEI_BIN"
  printf '%s\n' "$cur" >"${TEI_DIR}/version"
  tei_restart || fail "Going back failed too; see: journalctl -u 'tei@*' -n 50"
  fail "TEI was not updated; ${cur} is running again."
}

app_web() {
  printf 'http %s /docs\n' "$(tei_port embed)"
}

app_version() {
  [[ -r "${TEI_DIR}/version" ]] || return 1
  tr -d '[:space:]' <"${TEI_DIR}/version"
}

# ---- helpers ----------------------------------------------------------------

tei_latest() {
  local final v
  # /releases/latest redirects to /releases/tag/v<version>; no API limit applies.
  final=$(curl -fsL --retry 2 --max-time 30 -o /dev/null -w '%{url_effective}' "${TEI_REPO}/releases/latest") ||
    fail "Could not reach ${TEI_REPO} to find the newest version."
  v=${final##*/v}
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Could not read a version from ${final}."
  printf '%s' "$v"
}

# Everything the build needs lives in one folder that is removed afterwards.
# Every step is chained: this runs as a condition, where 'set -e' is off.
tei_build() {   # <version> -> ${TEI_DIR}/build/out/bin/text-embeddings-router
  local work="${TEI_DIR}/build"
  local -x RUSTUP_HOME="${work}/rustup" CARGO_HOME="${work}/cargo" TMPDIR=/var/tmp
  local -x CARGO_NET_RETRY=10   # hundreds of downloads: ride out a bad moment
  step "Installing the build tools"
  apt_quiet install --no-install-recommends git gcc g++ make pkg-config libssl-dev openssl || return 1
  rm -rf -- "${TEI_DIR:?}/build"
  install -d "$work" &&
    curl --proto '=https' --tlsv1.2 -fsSL --retry 2 -o "${work}/rustup.sh" https://sh.rustup.rs &&
    sh "${work}/rustup.sh" -y --quiet --profile minimal --default-toolchain none --no-modify-path || return 1
  step "Downloading TEI $1"
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "v$1" "$TEI_REPO" "${work}/src" || return 1
  step "Compiling TEI $1 (this takes a while)"
  # From the source folder: its rust-toolchain.toml picks the Rust version.
  ( cd "${work}/src" && "${CARGO_HOME}/bin/cargo" install --quiet --locked --path router -F ort --root "${work}/out" ) || return 1
  "${work}/out/bin/text-embeddings-router" --version
}

tei_place() {   # <version>
  install -o root -g root -m 0755 "${TEI_DIR}/build/out/bin/text-embeddings-router" "${TEI_BIN}.new"
  mv -f "${TEI_BIN}.new" "$TEI_BIN"
  printf '%s\n' "$1" >"${TEI_DIR}/version"
  rm -rf -- "${TEI_DIR:?}/build"
}

# Written once: after that they belong to the user.
tei_write_env() {
  install -d -m 0755 "$TEI_ETC"
  if [[ ! -e "${TEI_ETC}/tei.env" ]]; then
    install -m 0600 /dev/null "${TEI_ETC}/tei.env"
    cat >"${TEI_ETC}/tei.env" <<CONF
# TEI settings for both services, written once by proxmox-recipes. Every
# option is described in
#   https://huggingface.co/docs/text-embeddings-inference/cli_arguments
# After a change: systemctl restart 'tei@*'

# Clients send this as 'Authorization: Bearer <key>'. Remove the line to run
# without a key.
API_KEY=$(openssl rand -hex 32)
CONF
  fi
  tei_write_model embed 8080 "${TEI_EMBED_MODEL:-BAAI/bge-m3}"
  tei_write_model rerank 8081 "${TEI_RERANK_MODEL:-BAAI/bge-reranker-base}"
}

tei_write_model() {   # <service> <port> <model>
  if [[ -e "${TEI_ETC}/$1.env" ]]; then return 0; fi
  cat >"${TEI_ETC}/$1.env" <<CONF
# The model and port of tei@$1, written once by proxmox-recipes.
# After a change: systemctl restart tei@$1
# Vectors from different models cannot be compared: after changing an
# embedding model, everything already stored has to be embedded again.
MODEL_ID=$3
PORT=$2
# The longest text it reads, in tokens (2048 is about 1500 words), if the
# model allows that much; the rest of a longer one is ignored. Memory use grows much faster than this number.
MAX_BATCH_TOKENS=2048
CONF
}

tei_write_unit() {
  cat >"$TEI_UNIT" <<UNIT
# Written by proxmox-recipes. Every update writes this file again: change
# settings in ${TEI_ETC}, or use 'systemctl edit tei@.service'.
[Unit]
Description=Text Embeddings Inference (%i)
After=network-online.target
Wants=network-online.target

[Service]
User=${TEI_USER}
Group=${TEI_USER}
StateDirectory=tei
WorkingDirectory=${TEI_DATA}
Environment=HOME=${TEI_DATA}
Environment=HUGGINGFACE_HUB_CACHE=${TEI_DATA}/models
Environment=HF_HUB_DISABLE_TELEMETRY=1
EnvironmentFile=${TEI_ETC}/tei.env
EnvironmentFile=${TEI_ETC}/%i.env
ExecStart=${TEI_BIN} --hostname 0.0.0.0
Restart=on-failure
RestartSec=10
NoNewPrivileges=true
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT
}

tei_port() {   # <service>
  local port
  port=$(sed -n 's/^PORT=\([0-9]\{1,5\}\).*/\1/p' "${TEI_ETC}/$1.env" 2>/dev/null | tail -n 1)
  printf '%s' "${port:-8080}"
}

tei_restart() {
  local svc i port
  systemctl restart tei@embed tei@rerank || return 1
  for svc in embed rerank; do
    port=$(tei_port "$svc")
    step "Waiting for tei@${svc} on port ${port}"
    for (( i = 0; i < 300; i++ )); do
      if curl -fs -o /dev/null --max-time 5 "http://127.0.0.1:${port}/health"; then continue 2; fi
      sleep 2
    done
    return 1
  done
}
