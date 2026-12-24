#!/usr/bin/env bash
#
# ct/nodered.sh - Node-RED, automation flows built by wiring blocks together.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/nodered.sh)"
#
# From a local checkout (loads the scripts from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/nodered.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/nodered.sh
#
# Node-RED is an npm package; Node.js 24 comes from NodeSource's apt repository,
# the same one Node-RED's own Debian installer uses.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="Node-RED"
  APP_SLUG="nodered"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="nodered"
  APP_DEFAULT_CORES=2
  APP_DEFAULT_RAM_MB=1024
  APP_DEFAULT_DISK_GB=8
  APP_INSTALL_SCRIPT="install/nodered.sh"
}

app_summary_text() {
  say "  Login:     the editor account is in /root/nodered.creds inside the"
  say "             container"
}

app_notes_rows() {
  notes_row "Login" "\`pct exec ${CT_ID} -- cat /root/nodered.creds\`"
  notes_row "Web addresses in flows" "pages and webhooks a flow makes have no login unless you set \`httpNodeAuth\` (see docs)"
  notes_row "Settings" "\`/var/lib/node-red/settings.js\`, then \`systemctl restart nodered\`"
}

if [[ -n "${RECIPES_SRC:-}" ]]; then
  # shellcheck source=/dev/null
  source "${RECIPES_SRC%/}/misc/build.func"
else
  engine=$(curl -fsSL --retry 2 --max-time 30 \
    "https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/${RECIPES_REF:-main}/misc/build.func") || {
    printf 'proxmox-recipes: could not download misc/build.func\n' >&2
    exit 1
  }
  # shellcheck source=/dev/null
  source /dev/stdin <<<"$engine"
fi

recipe_main
