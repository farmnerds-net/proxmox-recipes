#!/usr/bin/env bash
#
# ct/overlook.sh - Overlook, your whole homelab on one read-only status page.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/overlook.sh)"
#
# From a local checkout (loads the engine from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/overlook.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/overlook.sh
#
# Overlook is one Go binary from the Linux archive attached to each GitHub
# release. It has no database; its config (overlook.yaml and .env, which its
# own setup page puts together) lives in /etc/overlook.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="Overlook"
  APP_SLUG="overlook"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="overlook"
  APP_DEFAULT_CORES=1
  APP_DEFAULT_RAM_MB=512    # the program itself needs far less
  APP_DEFAULT_DISK_GB=4     # one binary and a few config files; no database
  APP_INSTALL_SCRIPT="install/overlook.sh"
}

app_summary_text() {
  say "  Setup:     with no config yet, the web UI shows a setup page that asks for"
  say "             a code from the log. Inside the container:"
  say "             journalctl -u overlook | grep -i code"
  say "  Login:     none: anyone who can reach port 8080 sees the page. Keep it on"
  say "             a trusted network."
}

app_notes_rows() {
  notes_row "Setup" "the setup page asks for a code: \`pct exec ${CT_ID} -- journalctl -u overlook -n 30\`. Save the two files it makes in \`/etc/overlook\` (see docs), then \`systemctl restart overlook\`"
  notes_row "Login" "none: anyone who can reach port 8080 sees the page. Keep it on a trusted network"
  notes_row "Config" "\`/etc/overlook/overlook.yaml\` and \`/etc/overlook/.env\` (the keys it reads your homelab with)"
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
