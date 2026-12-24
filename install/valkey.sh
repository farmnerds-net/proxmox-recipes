# shellcheck shell=bash
#
# install/valkey.sh - Valkey, an in-memory data store.
#
# Runs inside the container, sourced by misc/install.func. Follows Valkey's
# official documentation:
#
#   Install:  https://valkey.io/topics/installation/ (Debian's own package)
#   Password: https://valkey.io/topics/security/ ('requirepass')
#   Memory:   https://valkey.io/topics/lru-cache/ ('maxmemory')
#
# Settings go in a file of their own, included at the end of Debian's
# valkey.conf: the last value wins, and package upgrades leave it alone.

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="6379/tcp"
  APP_CONFIG="/etc/valkey/recipe.conf (password in /root/valkey.creds)"
}

VK_CONF="/etc/valkey/valkey.conf"
VK_OWN="/etc/valkey/recipe.conf"
VK_CREDS="/root/valkey.creds"

app_install() {
  local pass mem
  step "Installing Valkey"
  apt_quiet install --no-install-recommends valkey-server valkey-tools openssl
  pass=$(openssl rand -hex 32)
  # Leave a quarter of the memory for the OS and for saving to disk.
  mem=$(awk '/^MemTotal:/ { print int($2 / 1024 * 3 / 4) }' /proc/meminfo)
  step "Writing ${VK_OWN}"
  install -m 0640 -g valkey /dev/null "$VK_OWN"
  cat >"$VK_OWN" <<CONF
# Written once by proxmox-recipes; the last value wins over valkey.conf.
# After a change: systemctl restart valkey-server
bind * -::*
requirepass ${pass}

# When this is full, writes fail. For a pure cache, let Valkey drop the least
# used keys instead: maxmemory-policy allkeys-lru
maxmemory ${mem}mb
maxmemory-policy noeviction
CONF
  printf '\n# Added by proxmox-recipes\ninclude %s\n' "$VK_OWN" >>"$VK_CONF"
  (umask 077; printf 'Password: %s\n' "$pass" >"$VK_CREDS")

  # PrivateUsers does not work in an unprivileged container.
  install -d /etc/systemd/system/valkey-server.service.d
  printf '[Service]\nPrivateUsers=false\n' >/etc/systemd/system/valkey-server.service.d/container.conf
  step "Starting Valkey"
  systemctl daemon-reload
  systemctl enable valkey-server >/dev/null 2>&1
  systemctl restart valkey-server || fail "Valkey did not start; see: journalctl -u valkey-server -n 50"
  vk_check
}

# The OS upgrade that 'recipe update' runs first has updated the package.
app_update() {
  vk_check
}

app_version() {
  valkey-server --version | sed -n 's/.* v=\([0-9.]*\).*/\1/p'
}

vk_check() {
  local i pass
  pass=$(sed -n 's/^requirepass "\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$VK_OWN" | tail -n 1)
  step "Checking Valkey"
  for (( i = 0; i < 30; i++ )); do
    if [[ "$(REDISCLI_AUTH="$pass" VALKEYCLI_AUTH="$pass" valkey-cli ping 2>/dev/null)" == PONG ]]; then
      return 0
    fi
    sleep 1
  done
  fail "Valkey does not answer; see: journalctl -u valkey-server -n 50"
}
