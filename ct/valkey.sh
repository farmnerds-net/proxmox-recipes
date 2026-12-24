#!/usr/bin/env bash
#
# ct/valkey.sh - Valkey, a fast in-memory data store (the open source Redis fork).
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/valkey.sh)"
#
# From a local checkout (loads the scripts from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/valkey.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/valkey.sh
#
# Valkey comes from Debian, so 'recipe update' keeps it patched with the OS.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="Valkey"
  APP_SLUG="valkey"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="valkey"
  APP_DEFAULT_CORES=1
  APP_DEFAULT_RAM_MB=1024
  APP_DEFAULT_DISK_GB=4
  APP_INSTALL_SCRIPT="install/valkey.sh"
}

app_summary_text() {
  say "  Connect:   port 6379, with the password in /root/valkey.creds inside"
  say "             the container"
}

app_notes_rows() {
  notes_row "Connect" "port 6379. Password: \`pct exec ${CT_ID} -- cat /root/valkey.creds\`"
  notes_row "Settings" "\`/etc/valkey/recipe.conf\`, then \`systemctl restart valkey-server\`"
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
