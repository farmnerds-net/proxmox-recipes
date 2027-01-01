# shellcheck shell=bash
#
# install/stirling-pdf.sh - Stirling PDF, a web app for PDF files.
#
# Runs inside the container, sourced by misc/install.func. Follows Stirling
# PDF's official documentation:
#
#   Install:  https://docs.stirlingpdf.com/Server/Install/JAR
#             ("Install with Java (JAR)": Java 25 and the conversion tools
#             from Debian, the with-login JAR of a release, its own system
#             user and a systemd service). The program and the data get
#             separate folders here, so the service cannot change its own
#             program: it keeps its files in the folder it is started from.
#   Login:    https://docs.stirlingpdf.com/Server/Security/Sign-in-and-Security
#             (the first admin from SECURITY_INITIALLOGIN_*, instead of the
#             well-known default password)
#   Memory:   https://docs.stirlingpdf.com/Server/Operations/Performance
#             (half the memory for Java, the rest for OCR and other tools)
#   Update:   the install page again: stop, replace the JAR, start, after
#             saving configs/.
#
# Release downloads: https://github.com/Stirling-Tools/Stirling-PDF/releases
# There is no checksum file; GitHub's API lists each download's SHA-256.

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="8080/tcp (web UI and API)"
  APP_CONFIG="/var/lib/stirling-pdf/configs/ (settings, database), /etc/stirling-pdf.env (overrides); admin login in /root/stirling-pdf.creds"
}

SP_REPO="https://github.com/Stirling-Tools/Stirling-PDF/releases"
SP_API="https://api.github.com/repos/Stirling-Tools/Stirling-PDF/releases/latest"
SP_ASSET="Stirling-PDF-with-login.jar"
SP_APP_DIR="/opt/stirling-pdf"
SP_JAR="${SP_APP_DIR}/${SP_ASSET}"
SP_START="${SP_APP_DIR}/start"
SP_VENV="${SP_APP_DIR}/venv"
SP_DATA_DIR="/var/lib/stirling-pdf"
SP_BACKUP_DIR="/var/backups/stirling-pdf"
SP_ENV="/etc/stirling-pdf.env"
SP_CREDS="/root/stirling-pdf.creds"
SP_UNIT="/etc/systemd/system/stirling-pdf.service"
SP_USER="stirlingpdf"
SP_PORT=8080

app_install() {
  local tmp
  sp_install_packages
  sp_ensure_user
  tmp=$(mktemp -d)
  sp_latest "$tmp"
  sp_fetch "$tmp"
  sp_place "$tmp"
  rm -rf -- "$tmp"
  sp_write_env
  sp_write_unit
  systemctl daemon-reload
  systemctl enable --now stirling-pdf >/dev/null 2>&1 ||
    fail "The stirling-pdf service did not start; see: journalctl -u stirling-pdf -n 50"
  if ! sp_wait_ready; then
    journalctl -u stirling-pdf -n 40 --no-pager >&2 || true
    fail "Stirling PDF did not get ready."
  fi
  # Only used while there are no users, so the password need not stay here.
  sed -i '/^SECURITY_INITIALLOGIN_/d' "$SP_ENV"
}

app_update() {
  local cur new tmp copy
  cur=$(app_version) ||
    fail "Cannot read the installed version from ${SP_APP_DIR}/version, so nothing was changed."
  sp_install_packages
  tmp=$(mktemp -d)
  sp_latest "$tmp"
  new=$(<"${tmp}/version")
  if [[ "$new" == "$cur" ]]; then
    rm -rf -- "$tmp"
    sp_write_unit
    systemctl daemon-reload
    # Loads Java and tool upgrades from the OS update, and the unit.
    systemctl restart stirling-pdf
    sp_wait_ready || fail "Stirling PDF did not come back; see: journalctl -u stirling-pdf -n 50"
    msg "Stirling PDF ${cur} is already the latest release."
    return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$new" "$cur" | sort -V | head -n 1)" == "$new" ]]; then
    fail "The newest release (${new}) is older than the installed ${cur}; not downgrading."
  fi

  step "Updating Stirling PDF ${cur} -> ${new}"
  sp_fetch "$tmp"          # download and verify before stopping anything
  install -d -m 0700 "$SP_BACKUP_DIR"
  copy="${SP_BACKUP_DIR}/configs-${cur}-$(date +%Y%m%d-%H%M%S).tar.gz"
  systemctl stop stirling-pdf
  if ! (umask 077 && tar -czf "$copy" -C "$SP_DATA_DIR" configs); then
    rm -f -- "$copy"
    systemctl start stirling-pdf || true
    fail "Could not save your settings to ${copy} (is the disk full?). Nothing was changed."
  fi
  msg "Saved your settings and database to ${copy}"

  mv -f "$SP_JAR" "${SP_JAR}.previous"
  sp_place "$tmp"
  rm -rf -- "$tmp"
  sp_write_unit
  systemctl daemon-reload
  systemctl start stirling-pdf || true
  if sp_wait_ready; then
    sp_prune_backups
    return 0
  fi
  journalctl -u stirling-pdf -n 40 --no-pager >&2 || true
  sp_roll_back "$cur" "$copy"
  fail "Stirling PDF ${new} did not start here, so ${cur} is running again with your saved settings."
}

app_web() {
  printf 'http %s /\n' "$(sp_port)"
}

app_version() {
  [[ -r "${SP_APP_DIR}/version" ]] || return 1
  tr -d '[:space:]' <"${SP_APP_DIR}/version"
}

# ---- helpers ----------------------------------------------------------------

# Upstream's list for Debian, plus fonts for documents that do not carry
# their own, and the Python modules PDF to WebP needs. Debian has no
# pdf2image package, so that one comes from PyPI into a virtualenv, which the
# service's PATH lists first.
sp_install_packages() {
  step "Installing Java and the PDF tools"
  apt_quiet install --no-install-recommends \
    openjdk-25-jre \
    tesseract-ocr tesseract-ocr-eng ocrmypdf ghostscript qpdf poppler-utils \
    python3 python3-venv python3-pil \
    fontconfig fonts-dejavu-core fonts-liberation \
    jq openssl
  install -d -o root -g root -m 0755 "$SP_APP_DIR"
  if [[ ! -x "${SP_VENV}/bin/python3" ]]; then
    python3 -m venv --system-site-packages "$SP_VENV"
  fi
  "${SP_VENV}/bin/python3" -m pip install --quiet --disable-pip-version-check \
    --root-user-action=ignore --upgrade pdf2image ||
    fail "Could not install the pdf2image Python module."
}

sp_ensure_user() {
  if ! getent passwd "$SP_USER" >/dev/null; then
    useradd --system --user-group --home-dir "$SP_DATA_DIR" --no-create-home \
      --shell /usr/sbin/nologin "$SP_USER"
  fi
  install -d -o "$SP_USER" -g "$SP_USER" -m 0750 "$SP_DATA_DIR"
  install -d -o "$SP_USER" -g "$SP_USER" -m 0750 "${SP_DATA_DIR}/tmp"
}

# Writes the newest release's version and JAR checksum into the work folder.
sp_latest() {   # <work folder>
  local work=$1 tag sum
  step "Looking up the newest release"
  curl -fsSL --retry 3 --max-time 30 -o "${work}/release.json" "$SP_API" ||
    fail "Could not ask GitHub for the newest Stirling PDF release."
  tag=$(jq -r '.tag_name' "${work}/release.json")
  [[ "$tag" =~ ^v[0-9]+(\.[0-9]+)+$ ]] || fail "Could not read the newest version from GitHub."
  sum=$(jq -r --arg n "$SP_ASSET" '.assets[] | select(.name == $n) | .digest // empty' "${work}/release.json")
  [[ "$sum" =~ ^sha256:[0-9a-f]{64}$ ]] || fail "Release ${tag} has no ${SP_ASSET} with a checksum."
  printf '%s\n' "${tag#v}" >"${work}/version"
  printf '%s\n' "${sum#sha256:}" >"${work}/sha256"
}

sp_fetch() {   # <work folder>: download and verify
  local work=$1 v
  v=$(<"${work}/version")
  step "Downloading Stirling PDF ${v}"
  curl -fsSL --retry 3 --speed-limit 20000 --speed-time 30 --max-time 1800 \
    -o "${work}/${SP_ASSET}" "${SP_REPO}/download/v${v}/${SP_ASSET}" ||
    fail "Could not download ${SP_REPO}/download/v${v}/${SP_ASSET}"
  printf '%s  %s\n' "$(<"${work}/sha256")" "${work}/${SP_ASSET}" | sha256sum -c --status - ||
    fail "The download does not match its checksum; nothing was installed."
  msg "Checksum matches"
}

sp_place() {   # <work folder>
  install -o root -g root -m 0644 "$1/${SP_ASSET}" "$SP_JAR"
  install -o root -g root -m 0644 "$1/version" "${SP_APP_DIR}/version"
}

# Root only: systemd reads it before it drops to the service user.
sp_write_env() {
  local pass
  if [[ -e "$SP_ENV" ]]; then return 0; fi
  step "Creating the admin login"
  pass=$(openssl rand -hex 16)
  (
    umask 077
    cat >"$SP_ENV" <<ENV
# Stirling PDF settings, written once by proxmox-recipes. These win over the
# app's own settings. After a change: systemctl restart stirling-pdf
# Names: https://docs.stirlingpdf.com/Server/Configuration
SERVER_PORT=${SP_PORT}
# No usage data to Stirling (PostHog, Scarf). Delete the line to choose in the app.
SYSTEM_ENABLEANALYTICS=false
SECURITY_INITIALLOGIN_USERNAME=admin
SECURITY_INITIALLOGIN_PASSWORD=${pass}
ENV
    cat >"$SP_CREDS" <<CREDS
username: admin
password: ${pass}
CREDS
  )
}

# In a Proxmox container Java sees the host's memory, not the container's, so
# its own percentage setting would allow far too much. /proc/meminfo has the
# container's size, and reading it at each start follows later changes.
sp_write_start() {
  cat >"$SP_START" <<START
#!/bin/sh
# Written by proxmox-recipes; every update writes it again. Java gets half of
# the container's memory, the rest is for OCR and the other tools.
heap_mb=\$(awk '/^MemTotal:/ { print int(\$2 / 2048) }' /proc/meminfo)
exec /usr/bin/java "-Xmx\${heap_mb}m" -XX:+ExitOnOutOfMemoryError \\
  -Djava.awt.headless=true -Djava.io.tmpdir=${SP_DATA_DIR}/tmp \\
  -jar ${SP_JAR}
START
  chmod 0755 "$SP_START"
}

sp_write_unit() {
  sp_write_start
  cat >"$SP_UNIT" <<UNIT
# Written by proxmox-recipes, from Stirling PDF's documentation:
#   https://docs.stirlingpdf.com/Server/Install/JAR
# Every update writes this file again. Put your own settings in
# ${SP_ENV}, or in a drop-in: systemctl edit stirling-pdf
[Unit]
Description=Stirling PDF
After=network-online.target
Wants=network-online.target

[Service]
User=${SP_USER}
Group=${SP_USER}
EnvironmentFile=${SP_ENV}
Environment=LANG=C.UTF-8
Environment=PATH=${SP_VENV}/bin:/usr/local/bin:/usr/bin:/bin
# /tmp is in memory on Debian 13; large PDFs belong on the disk.
Environment=TMPDIR=${SP_DATA_DIR}/tmp
WorkingDirectory=${SP_DATA_DIR}
ExecStart=${SP_START}
SuccessExitStatus=143
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
UMask=0027

[Install]
WantedBy=multi-user.target
UNIT
}

# The port in the env file, so a changed one is followed.
sp_port() {
  local port
  port=$(sed -n 's/^SERVER_PORT=\([0-9]\{1,5\}\)$/\1/p' "$SP_ENV" 2>/dev/null | tail -n 1)
  printf '%s' "${port:-$SP_PORT}"
}

# Ready means the status page reports UP. Gives up early if it keeps crashing.
sp_wait_ready() {
  local i port restarts
  port=$(sp_port)
  step "Waiting for Stirling PDF on port ${port}"
  for (( i = 0; i < 300; i++ )); do
    if curl -fs --max-time 5 "http://127.0.0.1:${port}/api/v1/info/status" 2>/dev/null |
      jq -e '.status == "UP"' >/dev/null 2>&1; then
      return 0
    fi
    restarts=$(systemctl show -p NRestarts --value stirling-pdf 2>/dev/null || true)
    if [[ "$restarts" =~ ^[0-9]+$ ]] && (( restarts >= 3 )); then return 1; fi
    sleep 1
  done
  return 1
}

# A newer version may have changed the database, so the old program only
# goes back together with the settings saved before the update.
sp_roll_back() {   # <old version> <saved copy>
  step "Going back to Stirling PDF $1"
  systemctl stop stirling-pdf || true
  rm -rf -- "${SP_DATA_DIR}/configs.failed"
  mv "${SP_DATA_DIR}/configs" "${SP_DATA_DIR}/configs.failed"
  tar -xzf "$2" -C "$SP_DATA_DIR"
  mv -f "${SP_JAR}.previous" "$SP_JAR"
  printf '%s\n' "$1" >"${SP_APP_DIR}/version"
  systemctl reset-failed stirling-pdf 2>/dev/null || true
  systemctl start stirling-pdf || true
  sp_wait_ready ||
    fail "Going back failed too; see: journalctl -u stirling-pdf -n 50. Your saved settings are in $2"
}

sp_prune_backups() {   # keep the newest two copies
  local old
  # shellcheck disable=SC2012  # our own file names, no odd characters
  ls -1t "$SP_BACKUP_DIR"/configs-*.tar.gz 2>/dev/null | tail -n +3 |
    while read -r old; do rm -f -- "$old"; done
}
