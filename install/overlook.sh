# shellcheck shell=bash
#
# install/overlook.sh - Overlook, your whole homelab on one read-only
# status page.
#
# Runs inside the container, sourced by misc/install.func. Follows
# Overlook's own documentation for running without Docker:
#
#   Install:  https://github.com/bnlqn/overlook#quick-start
#             ("Without Docker, each release has the binary for Linux on
#             amd64 and arm64, such as for an LXC container": download
#             overlook_<version>_linux_<amd64|arm64>.tar.gz from
#             https://github.com/bnlqn/overlook/releases, checked against
#             the release's checksums.txt)
#   Run:      'overlook -config /etc/overlook/overlook.yaml -listen :8080'.
#             It reads .env, icons/ and custom.css beside the config, shows
#             a setup page until the config exists, and writes nothing.
#   Account:  the image runs as an unprivileged user with every capability
#             dropped and no-new-privileges; the unit does the same.
#   Update:   replace the binary (there is no database or other state).
#
# Overlook holds a key for every source it reads, so the config files are
# readable by its service user only (https://github.com/bnlqn/overlook/blob/main/SECURITY.md).

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="8080/tcp (web UI)"
  APP_CONFIG="/etc/overlook/ (overlook.yaml and .env, saved from the setup page)"
}

OL_REPO="https://github.com/bnlqn/overlook/releases"
OL_APP_DIR="/opt/overlook"
OL_CONF_DIR="/etc/overlook"
OL_UNIT="/etc/systemd/system/overlook.service"
OL_USER="overlook"
OL_PORT=8080

app_install() {
  local tmp ver
  ver=$(ol_latest_version)
  ol_ensure_user
  tmp=$(mktemp -d)
  ol_fetch "$ver" "$tmp"
  ol_place "$ver" "$tmp"
  rm -rf "$tmp"
  ol_write_unit
  systemctl daemon-reload
  systemctl enable --now overlook >/dev/null 2>&1 ||
    fail "The overlook service did not start; see: journalctl -u overlook -n 50"
  ol_wait_ready
}

app_update() {
  local new cur tmp
  new=$(ol_latest_version)
  cur=$(app_version) || cur=""
  if [[ -z "$cur" ]]; then
    fail "Cannot read the installed version from ${OL_APP_DIR}/version, so nothing was changed. If you know it, write it back (echo 0.8.1 > ${OL_APP_DIR}/version) and run 'recipe update' again."
  fi
  if [[ "$new" == "$cur" ]]; then
    msg "Overlook ${cur} is already the latest release."
    return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$new" "$cur" | sort -V | head -n1)" == "$new" ]]; then
    fail "The newest release (${new}) is older than the installed ${cur}; not downgrading."
  fi

  step "Updating Overlook ${cur} -> ${new}"
  ol_ensure_user
  tmp=$(mktemp -d)
  ol_fetch "$new" "$tmp"          # download and verify before stopping anything
  systemctl stop overlook
  cp -p "${OL_APP_DIR}/overlook" "${OL_APP_DIR}/overlook.previous"
  cp -p "${OL_APP_DIR}/version" "${OL_APP_DIR}/version.previous"
  ol_place "$new" "$tmp"
  rm -rf "$tmp"
  ol_write_unit
  systemctl daemon-reload
  systemctl start overlook
  ol_wait_ready "The old program is ${OL_APP_DIR}/overlook.previous (with its version in version.previous): copy both back and start the service to go back."
}

app_web() {
  printf 'http %s /\n' "$(ol_port)"
}

app_version() {
  [[ -r "${OL_APP_DIR}/version" ]] || return 1
  tr -d '[:space:]' <"${OL_APP_DIR}/version"
}

# A port set in a drop-in ('systemctl edit overlook', a changed -listen) is
# the one to wait on.
ol_port() {
  local exec word port=$OL_PORT next=""
  exec=$(systemctl show -p ExecStart --value overlook 2>/dev/null || true)
  for word in $exec; do
    if [[ -n "$next" ]]; then
      if [[ "${word##*:}" =~ ^[0-9]{1,5}$ ]]; then port=${word##*:}; fi
      next=""
      continue
    fi
    case "$word" in
      -listen|--listen) next=1 ;;
      -listen=*|--listen=*)
        if [[ "${word##*:}" =~ ^[0-9]{1,5}$ ]]; then port=${word##*:}; fi ;;
    esac
  done
  printf '%s' "$port"
}

ol_arch() {
  case "$(dpkg --print-architecture)" in
    amd64) printf 'amd64' ;;
    arm64) printf 'arm64' ;;
    *) fail "Overlook has Linux downloads for amd64 and arm64 only, not $(dpkg --print-architecture)." ;;
  esac
}

ol_latest_version() {
  local final v
  # /releases/latest redirects to /releases/tag/v<version>; no API limit applies.
  final=$(curl -fsL --retry 2 --max-time 30 -o /dev/null -w '%{url_effective}' "${OL_REPO}/latest") ||
    fail "Could not reach ${OL_REPO} to find the newest version."
  v=${final##*/}
  v=${v#v}
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Could not read a version from ${final}."
  printf '%s' "$v"
}

ol_ensure_user() {
  if ! getent passwd "$OL_USER" >/dev/null; then
    useradd --system --user-group --no-create-home --home-dir /nonexistent \
      --shell /usr/sbin/nologin "$OL_USER"
  fi
  install -d -o root -g root -m 0755 "$OL_APP_DIR"
  # The config holds a key for every source Overlook reads: root writes it,
  # the service user reads it, nobody else.
  install -d -o root -g "$OL_USER" -m 0750 "$OL_CONF_DIR"
}

ol_fetch() {   # <version> <work folder>: download, verify, extract
  local v=$1 work=$2 name line
  name="overlook_${v}_linux_$(ol_arch).tar.gz"
  step "Downloading Overlook ${v}"
  curl -fsSL --retry 3 --speed-limit 20000 --speed-time 30 --max-time 600 \
    -o "${work}/${name}" "${OL_REPO}/download/v${v}/${name}" ||
    fail "Could not download ${OL_REPO}/download/v${v}/${name}"
  curl -fsSL --retry 2 --max-time 60 -o "${work}/checksums.txt" "${OL_REPO}/download/v${v}/checksums.txt" ||
    fail "Could not download the checksums.txt file of ${v}."
  line=$(grep -F "  ${name}" "${work}/checksums.txt" | grep -v '\.sbom\.json' || true)
  [[ -n "$line" ]] || fail "checksums.txt of ${v} has no line for ${name}."
  ( cd "$work" && printf '%s\n' "$line" | sha256sum -c --status - ) ||
    fail "The download does not match its checksum; nothing was installed."
  msg "Checksum matches"
  tar -xzf "${work}/${name}" -C "$work" overlook LICENSE overlook.example.yaml
  [[ -f "${work}/overlook" ]] || fail "The download does not hold the overlook program."
}

ol_place() {   # <version> <work folder>
  local v=$1 work=$2
  install -o root -g root -m 0755 "${work}/overlook" "${OL_APP_DIR}/overlook.new"
  mv -f "${OL_APP_DIR}/overlook.new" "${OL_APP_DIR}/overlook"
  printf '%s\n' "$v" >"${OL_APP_DIR}/version"
  install -o root -g root -m 0644 "${work}/LICENSE" "${OL_APP_DIR}/LICENSE"
  # Every source with comments: a starting point for writing the config by hand.
  install -o root -g root -m 0644 "${work}/overlook.example.yaml" "${OL_APP_DIR}/overlook.example.yaml"
}

ol_write_unit() {
  cat >"$OL_UNIT" <<UNIT
# Written by proxmox-recipes, from Overlook's documentation:
#   https://github.com/bnlqn/overlook#quick-start
# Every update writes this file again. Put your own settings in a drop-in:
#   systemctl edit overlook
# for example, to set the time zone that decides when "today" starts:
#   [Service]
#   Environment=TZ=Europe/Brussels
[Unit]
Description=Overlook
After=network-online.target
Wants=network-online.target
# No config: the setup page. A config that is there but wrong stops Overlook.

[Service]
User=${OL_USER}
Group=${OL_USER}
ExecStart=${OL_APP_DIR}/overlook -config ${OL_CONF_DIR}/overlook.yaml -listen :${OL_PORT}
Restart=on-failure
RestartSec=5
# The same lock-down upstream gives its container: it writes nothing, needs
# no capability and can gain none.
NoNewPrivileges=true
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT
}

# With no config yet the page is the setup page, which also answers on /.
ol_wait_ready() {   # [hint to print on failure]
  local port i
  port=$(ol_port)
  step "Waiting for Overlook on port ${port}"
  for (( i = 0; i < 60; i++ )); do
    if systemctl is-active --quiet overlook &&
      curl -fs -o /dev/null --max-time 5 "http://127.0.0.1:${port}/"; then
      return 0
    fi
    sleep 1
  done
  journalctl -u overlook -n 30 --no-pager >&2 || true
  fail "Overlook did not answer on port ${port}. ${1:-}"
}
