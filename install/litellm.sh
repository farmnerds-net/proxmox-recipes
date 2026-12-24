# shellcheck shell=bash
#
# install/litellm.sh - LiteLLM proxy, a gateway in front of your AI models.
#
# Runs inside the container, sourced by misc/install.func. Follows LiteLLM's
# official documentation:
#
#   Install:   https://docs.litellm.ai/docs/proxy/quick_start
#              (the 'litellm[proxy]' Python package and 'litellm --config')
#   Keys:      https://docs.litellm.ai/docs/proxy/virtual_keys
#              (needs PostgreSQL through DATABASE_URL, and a master key)
#   Database:  https://docs.litellm.ai/docs/proxy/prod
#              (the proxy runs 'prisma migrate deploy' itself when it starts;
#              the salt key must never change)
#   Web UI:    https://github.com/BerriAI/litellm/blob/main/litellm/ui/litellm-dashboard/build_ui.sh
#              (the Python package comes without the web UI, so it is built
#              from the same release's source with 'npm ci' and 'npm run build')
#
# Each release has its own folder with its own virtualenv, and 'current'
# links to the one in use, so an update is complete before the switch.

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="4000/tcp (API and web UI), 5432 on 127.0.0.1 only (PostgreSQL)"
  APP_CONFIG="/etc/litellm/ (config.yaml and litellm.env; login in /root/litellm.creds)"
}

LL_DIR="/opt/litellm"
LL_CURRENT="${LL_DIR}/current"
LL_ETC="/etc/litellm"
LL_ENV="${LL_ETC}/litellm.env"
LL_CONFIG="${LL_ETC}/config.yaml"
LL_STATE="/var/lib/litellm"
LL_USER="litellm"
LL_UNIT="/etc/systemd/system/litellm.service"
LL_CREDS="/root/litellm.creds"
LL_BACKUP="/var/backups/litellm"
LL_PORT=4000

app_install() {
  local ver
  step "Installing PostgreSQL and Python"
  apt_quiet install --no-install-recommends postgresql python3-venv git gnupg openssl
  ll_add_nodesource
  step "Installing Node.js"
  apt_quiet install --no-install-recommends nodejs
  ver=$(ll_latest)
  if ! getent passwd "$LL_USER" >/dev/null; then
    useradd --system --user-group --no-create-home --home-dir "$LL_STATE" \
      --shell /usr/sbin/nologin "$LL_USER"
  fi
  install -d -m 0755 "$LL_DIR"
  ll_build_release "$ver" || fail "Could not install LiteLLM ${ver}."
  ll_link "$ver"
  ll_write_config
  ll_write_unit
  step "Starting LiteLLM (the first start creates its tables)"
  systemctl daemon-reload
  systemctl enable litellm >/dev/null 2>&1
  systemctl restart litellm || fail "LiteLLM did not start; see: journalctl -u litellm -n 50"
  ll_wait_ready || {
    journalctl -u litellm -n 40 --no-pager >&2 || true
    fail "LiteLLM did not answer; see: journalctl -u litellm -n 50"
  }
}

app_update() {
  local new cur
  cur=$(app_version) || fail "Cannot read the installed version from ${LL_CURRENT}, so nothing was changed."
  new=$(ll_latest)
  if [[ "$new" == "$cur" ]]; then
    msg "LiteLLM ${cur} is already the latest release."
    return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$new" "$cur" | sort -V | head -n 1)" == "$new" ]]; then
    fail "The newest release (${new}) is older than the installed ${cur}; not downgrading."
  fi

  ll_build_release "$new" || {
    rm -rf -- "${LL_DIR:?}/${new}"
    fail "Could not install LiteLLM ${new}; ${cur} is still running, unchanged."
  }
  step "Switching LiteLLM ${cur} -> ${new}"
  systemctl stop litellm
  # A new release changes the database, so going back needs the old one too.
  install -d -o postgres -g postgres -m 0700 "$LL_BACKUP"
  ll_pg pg_dump --format=custom --file="${LL_BACKUP}/litellm.dump" litellm || {
    systemctl start litellm
    rm -rf -- "${LL_DIR:?}/${new}"
    fail "Could not save the database first; ${cur} is running again, unchanged."
  }
  ll_link "$new"
  ll_write_unit
  systemctl daemon-reload
  if systemctl start litellm && ll_wait_ready; then
    ll_remove_old "$new" "$cur"
    msg "LiteLLM is now ${new}. The old database is in ${LL_BACKUP}/litellm.dump."
    return 0
  fi

  journalctl -u litellm -n 40 --no-pager >&2 || true
  warn "LiteLLM ${new} does not work here; going back to ${cur}."
  systemctl stop litellm || true
  ll_link "$cur"
  if ! ll_pg dropdb --force litellm || ! ll_pg createdb --owner=litellm litellm ||
    ! ll_restore "${LL_BACKUP}/litellm.dump" ||
    ! systemctl start litellm || ! ll_wait_ready; then
    fail "Going back failed too; see: journalctl -u litellm -n 50. The database is in ${LL_BACKUP}/litellm.dump"
  fi
  rm -rf -- "${LL_DIR:?}/${new}"
  fail "LiteLLM was not updated; ${cur} is running again."
}

app_web() {
  printf 'http %s /ui/\n' "$(ll_port)"
}

app_version() {
  local target
  target=$(readlink "$LL_CURRENT") || return 1
  [[ "$target" =~ ^[0-9]+(\.[0-9]+)+$ ]] || return 1
  printf '%s' "$target"
}

# ---- helpers ----------------------------------------------------------------

ll_pg() {   # a PostgreSQL command as its admin user
  ( cd / && runuser -u postgres -- "$@" )
}

# As LiteLLM's own database user: nothing in the dump runs as the admin.
ll_restore() {   # <dump>
  local pass
  pass=$(sed -n 's|^DATABASE_URL=postgresql://litellm:\([^@]*\)@.*|\1|p' "$LL_ENV")
  PGPASSWORD="$pass" pg_restore --no-owner --no-privileges --exit-on-error \
    --host=127.0.0.1 --username=litellm --dbname=litellm <"$1"
}

# The web UI's build needs a newer Node.js than Debian has.
ll_add_nodesource() {
  step "Adding NodeSource's apt repository"
  curl -fsSL --retry 2 --max-time 30 https://deb.nodesource.com/gpgkey/nodesource.gpg.key |
    gpg --dearmor --yes -o /usr/share/keyrings/nodesource.gpg ||
    fail "Could not get NodeSource's signing key."
  chmod 0644 /usr/share/keyrings/nodesource.gpg
  cat >/etc/apt/sources.list.d/nodesource.sources <<'CONF'
Types: deb
URIs: https://deb.nodesource.com/node_24.x
Suites: nodistro
Components: main
Signed-By: /usr/share/keyrings/nodesource.gpg
CONF
  apt_quiet update
}

ll_latest() {
  local v url="https://pypi.org/pypi/litellm/json"
  v=$(curl -fsSL --retry 2 --max-time 60 "$url" |
    python3 -I -c 'import json, sys; print(json.load(sys.stdin)["info"]["version"])') ||
    fail "Could not read the newest version from ${url}."
  [[ "$v" =~ ^[0-9]+(\.[0-9]+)+$ ]] || fail "'${v}' from ${url} is not a release version."
  printf '%s' "$v"
}

# prisma is LiteLLM's database client. 'generate' writes code into the
# virtualenv and downloads its engine, kept beside it for the service to use.
# Every step is chained: this runs as a condition, where 'set -e' is off.
ll_build_release() {   # <version>
  local dir="${LL_DIR}/$1" proxy
  local -x TMPDIR=/var/tmp PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1 PIP_ROOT_USER_ACTION=ignore
  local -x PRISMA_BINARY_CACHE_DIR="${dir}/prisma" PRISMA_HIDE_UPDATE_MESSAGE=1 CHECKPOINT_DISABLE=1
  rm -rf -- "$dir"
  step "Installing LiteLLM $1"
  python3 -m venv "${dir}/venv" &&
    "${dir}/venv/bin/pip" install --quiet --upgrade pip &&
    "${dir}/venv/bin/pip" install --quiet "litellm[proxy]==$1" "prisma>=0.11.0,<1.0" || return 1
  step "Preparing its database client"
  proxy=$("${dir}/venv/bin/python" -c \
    'import importlib.util, pathlib; print(pathlib.Path(importlib.util.find_spec("litellm").origin).parent / "proxy")') &&
    PATH="${dir}/venv/bin:${PATH}" HOME="$dir" "${dir}/venv/bin/prisma" generate --schema "${proxy}/schema.prisma" >/dev/null || return 1
  # Should a later package bring the web UI again, that one is used.
  if [[ ! -e "${proxy}/_experimental/out/index.html" ]]; then
    ll_build_ui "$1" "${proxy}/_experimental/out" || return 1
  fi
  chmod -R a+rX "$dir"
}

ll_build_ui() {   # <version> <destination>
  local src="${LL_DIR}/ui-src" ui="${LL_DIR}/ui-src/litellm/ui/litellm-dashboard"
  local -x NEXT_TELEMETRY_DISABLED=1 npm_config_cache="${LL_DIR}/ui-src/.npm"
  # Checking the UI's types needs more memory than Node.js allows itself.
  local -x NODE_OPTIONS=--max-old-space-size=4096
  step "Building the web UI (this takes a few minutes)"
  rm -rf /opt/litellm/ui-src
  git -c advice.detachedHead=false clone --quiet --depth 1 --filter=blob:none --sparse \
    --branch "v$1" https://github.com/BerriAI/litellm "$src" &&
    git -C "$src" sparse-checkout set litellm/ui/litellm-dashboard &&
    npm --prefix "$ui" ci --no-fund --no-audit --no-update-notifier --loglevel=error &&
    ( cd "$ui" && npm run build ) &&
    mkdir -p "$2" && cp -r "${ui}/out/." "$2/" &&
    [[ -e "$2/index.html" ]] || return 1
  rm -rf /opt/litellm/ui-src
}

ll_link() {   # <version>
  ln -sfn "$1" "${LL_CURRENT}.new" && mv -Tf "${LL_CURRENT}.new" "$LL_CURRENT"
}

ll_remove_old() {   # <version to keep>...
  local d keep
  for d in "$LL_DIR"/[0-9]*; do
    [[ -d "$d" ]] || continue
    for keep in "$@"; do
      if [[ "${d##*/}" == "$keep" ]]; then continue 2; fi
    done
    rm -rf -- "$d"
  done
}

# Written once: after that they belong to the user.
ll_write_config() {
  local dbpass master
  if [[ -e "$LL_ENV" ]]; then return 0; fi
  step "Creating the database and the settings"
  dbpass=$(openssl rand -hex 24)
  master="sk-$(openssl rand -hex 32)"
  ll_pg psql -X -q -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE litellm LOGIN PASSWORD '${dbpass}';
CREATE DATABASE litellm OWNER litellm;
SQL
  install -d -m 0755 "$LL_ETC"
  install -m 0600 /dev/null "$LL_ENV"
  cat >"$LL_ENV" <<CONF
# LiteLLM settings, written once by proxmox-recipes. Updates leave this file
# alone. After a change: systemctl restart litellm

# The admin key, and the web UI's password (user: admin).
LITELLM_MASTER_KEY=${master}
# Encrypts the provider keys stored in the database. Never change it: they
# would become unreadable.
LITELLM_SALT_KEY=sk-$(openssl rand -hex 32)
DATABASE_URL=postgresql://litellm:${dbpass}@127.0.0.1:5432/litellm
# Lets the web UI add models.
STORE_MODEL_IN_DB=True
# Use the price list that comes with LiteLLM instead of downloading one.
LITELLM_LOCAL_MODEL_COST_MAP=True
LITELLM_PORT=${LL_PORT}

# Keys for AI providers go here, one per line, for example:
# ANTHROPIC_API_KEY=
CONF
  install -o root -g "$LL_USER" -m 0640 /dev/null "$LL_CONFIG"
  cat >"$LL_CONFIG" <<'CONF'
# LiteLLM's models, written once by proxmox-recipes. You can also add models
# in the web UI. Docs: https://docs.litellm.ai/docs/proxy/configs
# After a change: systemctl restart litellm
model_list: []
# A llama.cpp server on your network (replace the [] above):
#   - model_name: local
#     litellm_params:
#       model: openai/local
#       api_base: http://192.168.1.50:8080/v1
#       api_key: none

litellm_settings:
  telemetry: false
CONF
  (umask 077; printf 'User:                  admin\nPassword (master key): %s\n' "$master" >"$LL_CREDS")
}

ll_write_unit() {
  cat >"$LL_UNIT" <<UNIT
# Written by proxmox-recipes. Every update writes this file again: change
# settings in ${LL_ENV}, or use 'systemctl edit litellm'.
[Unit]
Description=LiteLLM proxy
After=network-online.target postgresql.service
Wants=network-online.target
Requires=postgresql.service

[Service]
User=${LL_USER}
Group=${LL_USER}
StateDirectory=litellm
StateDirectoryMode=0750
WorkingDirectory=${LL_STATE}
Environment=HOME=${LL_STATE}
Environment=PATH=${LL_CURRENT}/venv/bin:/usr/bin:/bin
Environment=PRISMA_BINARY_CACHE_DIR=${LL_CURRENT}/prisma
Environment=LITELLM_MIGRATION_DIR=${LL_STATE}/migrations
Environment=CHECKPOINT_DISABLE=1 PRISMA_HIDE_UPDATE_MESSAGE=1
Environment=LITELLM_PORT=${LL_PORT}
EnvironmentFile=${LL_ENV}
ExecStart=${LL_CURRENT}/venv/bin/litellm --config ${LL_CONFIG} --host 0.0.0.0 --port \${LITELLM_PORT} --telemetry False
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

ll_port() {
  local port
  port=$(sed -n 's/^LITELLM_PORT=\([0-9]\{1,5\}\).*/\1/p' "$LL_ENV" 2>/dev/null | tail -n 1)
  printf '%s' "${port:-$LL_PORT}"
}

# 'readiness' also checks the database.
ll_wait_ready() {
  local i port
  port=$(ll_port)
  step "Waiting for LiteLLM on port ${port}"
  for (( i = 0; i < 150; i++ )); do
    if curl -fs --max-time 5 "http://127.0.0.1:${port}/health/readiness" | grep -q '"connected"'; then
      return 0
    fi
    sleep 2
  done
  return 1
}
