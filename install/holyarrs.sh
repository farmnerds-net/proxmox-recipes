# shellcheck shell=bash
#
# install/holyarrs.sh - HolyArrs, one app for shows, movies and music.
#
# Runs inside the container, sourced by misc/install.func. Follows
# HolyArrs' own documentation for running without Docker in a Proxmox
# container:
#
#   Install:  https://github.com/HolyArrs/HolyArrs/blob/main/docs/run/proxmox.md
#             (the plain Linux download of a release, checked against the
#             release's SHA256SUMS; program in /opt/holyarrs, data in
#             /var/lib/holyarrs, a 'holyarrs' service user, a systemd
#             service on port 6262)
#   Run:      https://github.com/HolyArrs/HolyArrs/blob/main/docs/run/portable.md
#             ('./holyarrs -config <data folder>'; run it as its own user;
#             a restart from the app and a backup restore both exit and
#             expect the service manager to start it again)
#   Update:   the Proxmox page again: save the data folder, keep the old
#             program as holyarrs.previous, refuse an older version, wait
#             for /readyz. Never start an older program on data a newer
#             one changed: going back means restoring the saved copy.
#
# Release downloads: https://github.com/HolyArrs/HolyArrs/releases
#   holyarrs_<version>_linux_<amd64|arm64|armv7>.tar.gz and SHA256SUMS.

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="6262/tcp (web UI)"
  APP_CONFIG="/var/lib/holyarrs/ (database, settings, master key); /opt/holyarrs/ (program)"
}

HA_REPO="https://github.com/HolyArrs/HolyArrs/releases"
HA_APP_DIR="/opt/holyarrs"
HA_DATA_DIR="/var/lib/holyarrs"
HA_BACKUP_DIR="/var/backups/holyarrs"
HA_UNIT="/etc/systemd/system/holyarrs.service"
HA_USER="holyarrs"
HA_PORT=6262

app_install() {
  local tmp ver
  ver=$(ha_latest_version)
  ha_ensure_user
  tmp=$(mktemp -d)
  ha_fetch "$ver" "$tmp"
  ha_place "$ver" "$tmp"
  rm -rf "$tmp"
  ha_write_unit
  systemctl daemon-reload
  systemctl enable --now holyarrs >/dev/null 2>&1 ||
    fail "The holyarrs service did not start; see: journalctl -u holyarrs -n 50"
  ha_wait_ready
}

app_update() {
  local new cur copy tmp old
  new=$(ha_latest_version)
  cur=$(app_version) || cur=""
  if [[ -z "$cur" ]]; then
    fail "Cannot read the installed version from ${HA_APP_DIR}/version, so nothing was changed. If you know it, write it back (echo 1.2.3 > ${HA_APP_DIR}/version) and run 'recipe update' again."
  fi
  if [[ "$new" == "$cur" ]]; then
    msg "HolyArrs ${cur} is already the latest release."
    return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$new" "$cur" | sort -V | head -n1)" == "$new" ]]; then
    fail "The newest release (${new}) is older than the installed ${cur}; not downgrading."
  fi

  step "Updating HolyArrs ${cur} -> ${new}"
  ha_ensure_user
  tmp=$(mktemp -d)
  ha_fetch "$new" "$tmp"          # download and verify before stopping anything

  install -d -m 0700 "$HA_BACKUP_DIR"
  ha_check_room
  systemctl stop holyarrs
  copy="${HA_BACKUP_DIR}/config-before-${new}-$(date +%Y%m%d-%H%M%S).tar.gz"
  if ! ha_save_data "$copy"; then
    rm -f "$copy"
    systemctl start holyarrs || true
    fail "Could not save your data to ${copy} (is the disk full?). Nothing was changed."
  fi
  msg "Saved your settings and data to ${copy}"
  # Keep only the newest two copies.
  # shellcheck disable=SC2012
  ls -1t "$HA_BACKUP_DIR"/config-before-*.tar.gz 2>/dev/null | tail -n +3 |
    while read -r old; do rm -f "$old"; done

  cp -p "${HA_APP_DIR}/holyarrs" "${HA_APP_DIR}/holyarrs.previous"
  cp -p "${HA_APP_DIR}/version" "${HA_APP_DIR}/version.previous"
  ha_place "$new" "$tmp"
  rm -rf "$tmp"
  ha_write_unit
  systemctl daemon-reload
  systemctl start holyarrs
  ha_wait_ready "The old program is ${HA_APP_DIR}/holyarrs.previous and your saved copy is ${copy}; see docs/apps/holyarrs.md to go back."
}

app_web() {
  printf 'http %s /\n' "$(ha_port)"
}

app_version() {
  [[ -r "${HA_APP_DIR}/version" ]] || return 1
  tr -d '[:space:]' <"${HA_APP_DIR}/version"
}

# A port set in a drop-in ('systemctl edit holyarrs') is the one to wait on.
ha_port() {
  local env word port=$HA_PORT
  env=$(systemctl show -p Environment --value holyarrs 2>/dev/null || true)
  for word in $env; do
    case "$word" in
      HOLYARRS_PORT=*)
        if [[ "${word#HOLYARRS_PORT=}" =~ ^[0-9]{1,5}$ ]]; then port=${word#HOLYARRS_PORT=}; fi ;;
    esac
  done
  printf '%s' "$port"
}

ha_arch() {
  case "$(dpkg --print-architecture)" in
    amd64) printf 'amd64' ;;
    arm64) printf 'arm64' ;;
    armhf) printf 'armv7' ;;
    *) fail "HolyArrs has downloads for amd64, arm64 and armv7 only, not $(dpkg --print-architecture)." ;;
  esac
}

ha_latest_version() {
  local final v
  # /releases/latest redirects to /releases/tag/<version>; no API limit applies.
  final=$(curl -fsL --retry 2 --max-time 30 -o /dev/null -w '%{url_effective}' "${HA_REPO}/latest") ||
    fail "Could not reach ${HA_REPO} to find the newest version."
  v=${final##*/}
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Could not read a version from ${final}."
  printf '%s' "$v"
}

ha_ensure_user() {
  if ! getent passwd "$HA_USER" >/dev/null; then
    useradd --system --user-group --home-dir "$HA_DATA_DIR" --no-create-home \
      --shell /usr/sbin/nologin "$HA_USER"
  fi
  install -d -o "$HA_USER" -g "$HA_USER" -m 0750 "$HA_DATA_DIR"
  install -d -o root -g root -m 0755 "$HA_APP_DIR"
}

ha_fetch() {   # <version> <work folder>: download, verify, extract
  local v=$1 work=$2 stem line
  stem="holyarrs_${v}_linux_$(ha_arch)"
  step "Downloading HolyArrs ${v}"
  curl -fsSL --retry 3 --speed-limit 20000 --speed-time 30 --max-time 600 -o "${work}/${stem}.tar.gz" "${HA_REPO}/download/${v}/${stem}.tar.gz" ||
    fail "Could not download ${HA_REPO}/download/${v}/${stem}.tar.gz"
  curl -fsSL --retry 2 --max-time 60 -o "${work}/SHA256SUMS" "${HA_REPO}/download/${v}/SHA256SUMS" ||
    fail "Could not download the SHA256SUMS file of ${v}."
  line=$(grep -F "  ${stem}.tar.gz" "${work}/SHA256SUMS" || true)
  [[ -n "$line" ]] || fail "SHA256SUMS of ${v} has no line for ${stem}.tar.gz."
  ( cd "$work" && printf '%s\n' "$line" | sha256sum -c --status - ) ||
    fail "The download does not match its checksum; nothing was installed."
  msg "Checksum matches"
  tar -xzf "${work}/${stem}.tar.gz" -C "$work"
  [[ -f "${work}/${stem}/holyarrs" ]] || fail "The download does not hold the holyarrs program."
}

ha_place() {   # <version> <work folder>
  local v=$1 work=$2 stem f
  stem="holyarrs_${v}_linux_$(ha_arch)"
  install -o root -g root -m 0755 "${work}/${stem}/holyarrs" "${HA_APP_DIR}/holyarrs.new"
  mv -f "${HA_APP_DIR}/holyarrs.new" "${HA_APP_DIR}/holyarrs"
  printf '%s\n' "$v" >"${HA_APP_DIR}/version"
  for f in LICENSE THIRD_PARTY_NOTICES.md; do
    if [[ -f "${work}/${stem}/${f}" ]]; then
      install -o root -g root -m 0644 "${work}/${stem}/${f}" "${HA_APP_DIR}/${f}"
    fi
  done
}

# The saved copy leaves out the picture cache, logs and HolyArrs' own backups:
# they are large and HolyArrs makes them again.
ha_save_data() {   # <archive>
  local data
  data=$(basename "$HA_DATA_DIR")
  tar -czf "$1" --exclude="${data}/artwork" --exclude="${data}/backups" --exclude="${data}/logs" \
    -C "$(dirname "$HA_DATA_DIR")" "$data" && chmod 0600 "$1"
}

ha_check_room() {
  local need_kb free_kb
  need_kb=$(du -sk --exclude="${HA_DATA_DIR}/artwork" --exclude="${HA_DATA_DIR}/backups" \
    --exclude="${HA_DATA_DIR}/logs" "$HA_DATA_DIR" | awk '{print $1}')
  free_kb=$(df -Pk "$HA_BACKUP_DIR" | awk 'NR==2 {print $4}')
  if (( ${free_kb:-0} < ${need_kb:-0} + 10240 )); then
    fail "Not enough room in ${HA_BACKUP_DIR} to save your data first (${need_kb} KB needed, ${free_kb} KB free). HolyArrs was not stopped; make the container's disk bigger and run 'recipe update' again."
  fi
}

ha_write_unit() {
  cat >"$HA_UNIT" <<UNIT
# Written by proxmox-recipes, from HolyArrs' documentation:
#   https://github.com/HolyArrs/HolyArrs/blob/main/docs/run/proxmox.md
# Every update writes this file again. Put your own settings in a drop-in:
#   systemctl edit holyarrs
# for example, for another port:
#   [Service]
#   Environment=HOLYARRS_PORT=8080
[Unit]
Description=HolyArrs
After=network-online.target
Wants=network-online.target

[Service]
User=${HA_USER}
Group=${HA_USER}
ExecStart=${HA_APP_DIR}/holyarrs -config ${HA_DATA_DIR}
# A restart from the app and a backup restore both exit and expect to be started again.
Restart=always
RestartSec=3
NoNewPrivileges=true
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
UNIT
}

# /healthz answers while HolyArrs opens or updates its data and says "failed"
# when it gave up; /readyz answers only once it is really ready.
ha_wait_ready() {   # [hint to print on failure]
  local port i state first now
  port=$(ha_port)
  first=$(systemctl show -p NRestarts --value holyarrs 2>/dev/null | tr -cd '0-9' || true)
  step "Waiting for HolyArrs on port ${port}"
  for (( i = 0; i < 300; i++ )); do
    if curl -fs -o /dev/null --max-time 5 "http://127.0.0.1:${port}/readyz"; then
      return 0
    fi
    state=$(curl -s --max-time 5 "http://127.0.0.1:${port}/healthz" 2>/dev/null || true)
    case "$state" in
      *'"failed"'*)
        journalctl -u holyarrs -n 30 --no-pager >&2 || true
        fail "HolyArrs could not start. ${1:-}" ;;
    esac
    now=$(systemctl show -p NRestarts --value holyarrs 2>/dev/null | tr -cd '0-9' || true)
    if [[ -n "$first" && -n "$now" ]] && (( now - first >= 3 )); then
      journalctl -u holyarrs -n 30 --no-pager >&2 || true
      fail "HolyArrs keeps stopping right after it starts. ${1:-}"
    fi
    sleep 1
  done
  journalctl -u holyarrs -n 30 --no-pager >&2 || true
  fail "HolyArrs was not ready within 5 minutes. ${1:-}"
}
