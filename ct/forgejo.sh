#!/usr/bin/env bash
#
# ct/forgejo.sh - Forgejo, a self-hosted Git service (repos, issues, pull requests).
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/forgejo.sh)"
#
# From a local checkout (loads the scripts from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/forgejo.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/forgejo.sh
#
# Forgejo is one Go binary, checked against the project's GPG key. It uses
# SQLite, which upstream recommends for small installs.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="Forgejo"
  APP_SLUG="forgejo"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="forgejo"
  APP_DEFAULT_CORES=2
  APP_DEFAULT_RAM_MB=2048
  APP_DEFAULT_DISK_GB=32
  APP_INSTALL_SCRIPT="install/forgejo.sh"
}

app_summary_text() {
  say "  Login:     the admin account is in /root/forgejo.creds inside the"
  say "             container. Sign-up is off: the admin adds users."
}

app_notes_rows() {
  notes_row "Login" "\`pct exec ${CT_ID} -- cat /root/forgejo.creds\`. Sign-up is off: the admin adds users"
  notes_row "Settings" "\`/etc/forgejo/app.ini\`, then \`systemctl restart forgejo\`. If the IP changes, change \`ROOT_URL\` and \`DOMAIN\`"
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
