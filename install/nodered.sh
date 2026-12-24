# shellcheck shell=bash
#
# install/nodered.sh - Node-RED, automation flows built by wiring blocks.
#
# Runs inside the container, sourced by misc/install.func. Follows Node-RED's
# official documentation:
#
#   Install:  https://nodered.org/docs/getting-started/local
#             ('npm install -g --unsafe-perm node-red')
#   Service:  https://github.com/node-red/linux-installers (its unit and its
#             Node.js source, NodeSource 24. The installer script itself can
#             only run Node-RED as root when root starts it, so it is not used)
#   Login:    https://nodered.org/docs/user-guide/runtime/securing-node-red
#             (adminAuth, added to upstream's own settings file)

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="1880/tcp (editor and anything your flows serve)"
  APP_CONFIG="/var/lib/node-red/settings.js (login in /root/nodered.creds)"
}

NR_USER="nodered"
NR_DATA="/var/lib/node-red"
NR_SETTINGS="${NR_DATA}/settings.js"
NR_MODULES="/usr/lib/node_modules/node-red"
NR_UNIT="/etc/systemd/system/nodered.service"
NR_CREDS="/root/nodered.creds"

app_install() {
  nr_add_nodesource
  step "Installing Node.js"
  # The build tools and git are for add-on nodes that need them.
  apt_quiet install --no-install-recommends nodejs build-essential python3 git openssl
  nr_npm_install latest || fail "Could not install Node-RED."
  if ! getent passwd "$NR_USER" >/dev/null; then
    useradd --system --user-group --no-create-home --home-dir "$NR_DATA" \
      --shell /usr/sbin/nologin "$NR_USER"
  fi
  install -d -o "$NR_USER" -g "$NR_USER" -m 0750 "$NR_DATA"
  nr_write_settings
  nr_write_unit
  step "Starting Node-RED"
  systemctl daemon-reload
  systemctl enable nodered >/dev/null 2>&1
  systemctl restart nodered || fail "Node-RED did not start; see: journalctl -u nodered -n 50"
  nr_wait_ready || fail "Node-RED did not answer; see: journalctl -u nodered -n 50"
}

app_update() {
  local new cur
  cur=$(app_version) || fail "Cannot read the installed version from ${NR_MODULES}, so nothing was changed."
  new=$(npm view node-red version) || fail "Could not ask npm for the newest version; nothing was changed."
  [[ "$new" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "'${new}' is not a release version."
  if [[ "$new" == "$cur" ]]; then
    msg "Node-RED ${cur} is already the latest release."
    return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$new" "$cur" | sort -V | head -n 1)" == "$new" ]]; then
    fail "The newest release (${new}) is older than the installed ${cur}; not downgrading."
  fi

  step "Updating Node-RED ${cur} -> ${new}"
  if nr_npm_install "$new" && systemctl restart nodered && nr_wait_ready; then
    msg "Node-RED is now ${new}. Your flows and settings were not changed."
    return 0
  fi
  journalctl -u nodered -n 30 --no-pager >&2 || true
  warn "Node-RED ${new} does not work here; going back to ${cur}."
  if ! nr_npm_install "$cur" || ! systemctl restart nodered || ! nr_wait_ready; then
    fail "Going back failed too; see: journalctl -u nodered -n 50"
  fi
  fail "Node-RED was not updated; ${cur} is running again."
}

app_web() {
  printf 'http %s /\n' "$(nr_port)"
}

app_version() {
  node -p "require('${NR_MODULES}/package.json').version"
}

# ---- helpers ----------------------------------------------------------------

nr_add_nodesource() {
  step "Adding NodeSource's apt repository"
  apt_quiet install --no-install-recommends gnupg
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

nr_npm_install() {   # <version>
  step "Installing Node-RED ($1)"
  npm install --global --unsafe-perm --no-fund --no-audit --no-update-notifier --loglevel=error "node-red@$1"
}

# Upstream's commented settings file, with this added at the end.
nr_write_settings() {
  local pass hash
  if [[ -e "$NR_SETTINGS" ]]; then return 0; fi
  step "Writing ${NR_SETTINGS}"
  pass=$(openssl rand -hex 16)
  hash=$(cd "$NR_MODULES" && PASS="$pass" node -e \
    'console.log(require("bcryptjs").hashSync(process.env.PASS, 10))')
  [[ "$hash" == \$2* ]] || fail "Could not make the password hash."
  install -o "$NR_USER" -g "$NR_USER" -m 0600 "${NR_MODULES}/settings.js" "$NR_SETTINGS"
  cat >>"$NR_SETTINGS" <<CONF

// ---- Added by proxmox-recipes ----
// The editor's login. For another password: 'node-red admin hash-pw'.
module.exports.adminAuth = {
    type: "credentials",
    users: [{ username: "admin", password: "${hash}", permissions: "*" }]
};
// Encrypts the passwords stored in flows. Changing it makes them unreadable.
module.exports.credentialSecret = "$(openssl rand -hex 32)";
CONF
  (umask 077; printf 'User:     admin\nPassword: %s\n' "$pass" >"$NR_CREDS")
}

nr_write_unit() {
  cat >"$NR_UNIT" <<UNIT
# Written by proxmox-recipes, from https://github.com/node-red/linux-installers
[Unit]
Description=Node-RED
Documentation=https://nodered.org/docs/
After=network-online.target
Wants=network-online.target

[Service]
User=${NR_USER}
Group=${NR_USER}
WorkingDirectory=${NR_DATA}
Environment=HOME=${NR_DATA}
Environment=NODE_RED_DISABLE_TELEMETRY=1
ExecStart=/usr/bin/node-red --userDir ${NR_DATA}
KillSignal=SIGINT
Restart=on-failure
RestartSec=20
NoNewPrivileges=true
ProtectSystem=full
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT
}

nr_port() {
  local port
  port=$(sed -n 's/^ *uiPort:.*[^0-9]\([0-9]\{2,5\}\),.*/\1/p' "$NR_SETTINGS" 2>/dev/null | head -n 1)
  printf '%s' "${port:-1880}"
}

nr_wait_ready() {
  local i port
  port=$(nr_port)
  step "Waiting for Node-RED on port ${port}"
  for (( i = 0; i < 90; i++ )); do
    if curl -fs -o /dev/null --max-time 5 "http://127.0.0.1:${port}/"; then
      return 0
    fi
    sleep 1
  done
  return 1
}
