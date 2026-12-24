# shellcheck shell=bash
#
# install/forgejo.sh - Forgejo, a self-hosted Git service.
#
# Runs inside the container, sourced by misc/install.func. Follows Forgejo's
# official documentation:
#
#   Install:  https://forgejo.org/docs/latest/admin/installation/binary/
#             (the release binary, a git user, /var/lib/forgejo,
#             /etc/forgejo and a systemd unit like the project's own)
#   Verify:   https://forgejo.org/download/ (the binary's GPG signature,
#             with the key fetched again each time as that page advises)
#   Setup:    https://forgejo.org/docs/latest/admin/config-cheat-sheet/
#             The settings the web installer would ask for are written
#             instead, so nobody else can finish the setup first.
#   Update:   https://forgejo.org/docs/latest/admin/upgrade/
#             (back up, replace the binary, restart: it migrates its own data)

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="3000/tcp (web UI), 22/tcp (Git over SSH)"
  APP_CONFIG="/etc/forgejo/app.ini (admin login in /root/forgejo.creds)"
}

FJ_API="https://codeberg.org/api/v1/repos/forgejo/forgejo/releases/latest"
FJ_REPO="https://codeberg.org/forgejo/forgejo"
FJ_KEY="EB114F5E6C0DC2BCDD183550A4B61A2DC5923710"
FJ_BIN="/usr/local/bin/forgejo"
FJ_INI="/etc/forgejo/app.ini"
FJ_DATA="/var/lib/forgejo"
FJ_UNIT="/etc/systemd/system/forgejo.service"
FJ_CREDS="/root/forgejo.creds"
FJ_BACKUP="/var/backups/forgejo"
FJ_ADMIN="forgejo-admin"

app_install() {
  local ver tmp pass
  step "Installing Git and OpenSSH"
  apt_quiet install --no-install-recommends git git-lfs openssh-server gnupg openssl jq sqlite3
  ver=$(fj_latest)
  tmp=$(mktemp -d /var/tmp/forgejo.XXXXXX)
  fj_fetch "$ver" "$tmp"
  if ! getent passwd git >/dev/null; then
    adduser --quiet --system --shell /bin/bash --gecos 'Git Version Control' \
      --group --disabled-password --home /home/git git
  fi
  install -d -o git -g git -m 0750 "$FJ_DATA"
  install -d -o root -g git -m 0750 "${FJ_INI%/*}"
  fj_place "$tmp"
  rm -rf -- "$tmp"
  fj_write_ini

  step "Creating the database and the admin account"
  fj_run migrate >/dev/null
  pass=$(openssl rand -hex 16)
  fj_run admin user create --admin --username "$FJ_ADMIN" --password "$pass" \
    --email "admin@localhost.localdomain" --must-change-password=false >/dev/null
  (umask 077; printf 'User:     %s\nPassword: %s\n' "$FJ_ADMIN" "$pass" >"$FJ_CREDS")

  step "Starting Forgejo"
  systemctl daemon-reload
  systemctl enable forgejo >/dev/null 2>&1
  systemctl restart forgejo || fail "Forgejo did not start; see: journalctl -u forgejo -n 50"
  fj_wait_ready || fail "Forgejo did not answer; see: journalctl -u forgejo -n 50"
}

app_update() {
  local new cur tmp
  cur=$(app_version)
  [[ -n "$cur" ]] || fail "Cannot read the installed version from ${FJ_BIN}, so nothing was changed."
  new=$(fj_latest)
  if [[ "$new" == "$cur" ]]; then
    msg "Forgejo ${cur} is already the latest release."
    return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$new" "$cur" | sort -V | head -n 1)" == "$new" ]]; then
    fail "The newest release (${new}) is older than the installed ${cur}; not downgrading."
  fi

  tmp=$(mktemp -d /var/tmp/forgejo.XXXXXX)
  fj_fetch "$new" "$tmp"          # download and verify before stopping anything
  step "Updating Forgejo ${cur} -> ${new}"
  systemctl stop forgejo
  # A new release changes the database, so going back needs the old one too.
  install -d -m 0700 "$FJ_BACKUP"
  cp -p "$FJ_BIN" "${FJ_BACKUP}/forgejo"
  cp -p "$FJ_UNIT" "${FJ_BACKUP}/forgejo.service"
  fj_copy_db "$(fj_db)" "${FJ_BACKUP}/forgejo.db"
  fj_place "$tmp"
  rm -rf -- "$tmp"
  systemctl daemon-reload
  if systemctl start forgejo && fj_wait_ready; then
    msg "Forgejo is now ${new}. The old program and database are in ${FJ_BACKUP}."
    return 0
  fi

  journalctl -u forgejo -n 30 --no-pager >&2 || true
  warn "Forgejo ${new} does not work here; going back to ${cur}."
  systemctl stop forgejo || true
  install -m 0755 "${FJ_BACKUP}/forgejo" "$FJ_BIN"
  install -m 0644 "${FJ_BACKUP}/forgejo.service" "$FJ_UNIT"
  rm -f -- "$(fj_db)-wal" "$(fj_db)-shm"
  install -o git -g git -m 0640 "${FJ_BACKUP}/forgejo.db" "$(fj_db)"
  systemctl daemon-reload
  if ! systemctl start forgejo || ! fj_wait_ready; then
    fail "Going back failed too; see: journalctl -u forgejo -n 50"
  fi
  fail "Forgejo was not updated; ${cur} is running again."
}

app_web() {
  printf 'http %s /\n' "$(fj_port)"
}

app_version() {
  "$FJ_BIN" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1
}

# ---- helpers ----------------------------------------------------------------

fj_run() {   # forgejo <args...> as its own user
  ( cd "$FJ_DATA" && runuser -u git -- env HOME=/home/git USER=git \
      FORGEJO_WORK_DIR="$FJ_DATA" "$FJ_BIN" --config "$FJ_INI" "$@" )
}

fj_latest() {
  local v
  v=$(curl -fsSL --retry 2 --max-time 30 "$FJ_API" | jq -r .tag_name) ||
    fail "Could not reach ${FJ_API} to find the newest version."
  v=${v#v}
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "'${v}' is not a release version."
  printf '%s' "$v"
}

fj_fetch() {   # <version> <work folder>
  local v=$1 work=$2 name status
  case "$(dpkg --print-architecture)" in
    amd64|arm64) name="forgejo-${v}-linux-$(dpkg --print-architecture)" ;;
    *) fail "Forgejo has Linux downloads for amd64 and arm64 only." ;;
  esac
  step "Downloading Forgejo ${v}"
  if ! curl -fsSL --retry 3 --max-time 600 -o "${work}/forgejo" "${FJ_REPO}/releases/download/v${v}/${name}" ||
    ! curl -fsSL --retry 3 --max-time 60 -o "${work}/forgejo.asc" "${FJ_REPO}/releases/download/v${v}/${name}.asc" ||
    ! curl -fsSL --retry 3 --max-time 60 -o "${work}/key.asc" \
      "https://keys.openpgp.org/vks/v1/by-fingerprint/${FJ_KEY}"; then
    fail "Could not download Forgejo ${v} and its signature."
  fi
  install -d -m 0700 "${work}/gpg"
  gpg --homedir "${work}/gpg" --batch --quiet --import "${work}/key.asc" 2>/dev/null ||
    fail "Could not read Forgejo's signing key."
  status=$(gpg --homedir "${work}/gpg" --batch --status-fd 1 \
    --verify "${work}/forgejo.asc" "${work}/forgejo" 2>/dev/null) ||
    fail "The download's signature is not valid; nothing was installed."
  # GOODSIG: neither the key nor the signature is expired or revoked. The last
  # field of VALIDSIG is the primary key; signing uses a subkey.
  if ! grep -q '^\[GNUPG:\] GOODSIG ' <<<"$status" ||
    ! grep -qE "^\[GNUPG:\] VALIDSIG .* ${FJ_KEY}\$" <<<"$status"; then
    fail "The download is not signed by Forgejo's key; nothing was installed."
  fi
  msg "Signature matches"
}

fj_place() {   # <work folder>
  install -o root -g root -m 0755 "$1/forgejo" "${FJ_BIN}.new"
  mv -f "${FJ_BIN}.new" "$FJ_BIN"
  cat >"$FJ_UNIT" <<UNIT
# Written by proxmox-recipes, from Forgejo's contrib/systemd/forgejo.service.
# Every update writes this file again: use 'systemctl edit forgejo'.
[Unit]
Description=Forgejo
After=network-online.target
Wants=network-online.target

[Service]
Type=exec
User=git
Group=git
WorkingDirectory=${FJ_DATA}
Environment=USER=git HOME=/home/git FORGEJO_WORK_DIR=${FJ_DATA}
ExecStart=${FJ_BIN} web --config ${FJ_INI}
Restart=always
RestartSec=2s

[Install]
WantedBy=multi-user.target
UNIT
}

fj_write_ini() {
  local ip
  if [[ -e "$FJ_INI" ]]; then return 0; fi
  step "Writing ${FJ_INI}"
  ip=$(ip -4 -o addr show dev eth0 scope global | awk '{ sub(/\/.*/, "", $4); print $4; exit }')
  install -o root -g git -m 0640 /dev/null "$FJ_INI"
  cat >"$FJ_INI" <<CONF
; Written once by proxmox-recipes. Every setting is described in
;   https://forgejo.org/docs/latest/admin/config-cheat-sheet/
; After a change: systemctl restart forgejo
APP_NAME = Forgejo
RUN_USER = git
RUN_MODE = prod
WORK_PATH = ${FJ_DATA}

[server]
; The address people use. Change both if the IP or name changes.
DOMAIN = ${ip}
ROOT_URL = http://${ip}:3000/
HTTP_PORT = 3000
LFS_START_SERVER = true
LFS_JWT_SECRET = $("$FJ_BIN" generate secret LFS_JWT_SECRET)

[database]
DB_TYPE = sqlite3
PATH = ${FJ_DATA}/data/forgejo.db

[security]
; Skips the web installer.
INSTALL_LOCK = true
SECRET_KEY = $("$FJ_BIN" generate secret SECRET_KEY)
INTERNAL_TOKEN = $("$FJ_BIN" generate secret INTERNAL_TOKEN)

[oauth2]
JWT_SECRET = $("$FJ_BIN" generate secret JWT_SECRET)

[service]
; The admin adds users. Set to false to let anyone sign up.
DISABLE_REGISTRATION = true

[mailer]
; For password resets and notifications; see the page above.
ENABLED = false
CONF
}

fj_db() {
  sed -n 's/^PATH *= *\(.*\.db\) *$/\1/p' "$FJ_INI" | head -n 1
}

# Only SQLite, the database this recipe sets up, can be saved here.
fj_copy_db() {   # <from> <to>
  [[ -f "$1" ]] || fail "No SQLite database at '${1}'. Start Forgejo again and update it by hand."
  rm -f -- "$2"
  sqlite3 "$1" ".backup '$2'"
}

fj_port() {
  local port
  port=$(sed -n 's/^HTTP_PORT *= *\([0-9]\{1,5\}\) *$/\1/p' "$FJ_INI" 2>/dev/null | head -n 1)
  printf '%s' "${port:-3000}"
}

fj_wait_ready() {
  local i port
  port=$(fj_port)
  step "Waiting for Forgejo on port ${port}"
  for (( i = 0; i < 90; i++ )); do
    if curl -fs -o /dev/null --max-time 5 "http://127.0.0.1:${port}/api/healthz"; then
      return 0
    fi
    sleep 1
  done
  return 1
}
