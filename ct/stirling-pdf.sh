#!/usr/bin/env bash
#
# ct/stirling-pdf.sh - Stirling PDF, a web app for editing, converting,
# signing and OCRing PDF files.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/stirling-pdf.sh)"
#
# From a local checkout (loads the engine from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/stirling-pdf.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/stirling-pdf.sh
#
# Stirling PDF is one Java program, installed from the JAR attached to each
# GitHub release, with the OCR and PDF tools it uses from Debian.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="Stirling PDF"
  APP_SLUG="stirling-pdf"
  APP_DEBIAN_RELEASE=13     # Java 25 and QPDF 12, which Stirling PDF needs
  APP_DEFAULT_HOSTNAME="stirling-pdf"
  APP_DEFAULT_CORES=4
  APP_DEFAULT_RAM_MB=4096   # upstream's size for 1-10 users
  APP_DEFAULT_DISK_GB=16    # upstream says 10, plus room for the update copies
  APP_INSTALL_SCRIPT="install/stirling-pdf.sh"
}

app_summary_text() {
  say "  Login:     the admin account is in /root/stirling-pdf.creds inside the"
  say "             container. The free plan allows 5 users."
  say "  Email:     invites can go out by email; add SMTP details in"
  say "             Settings > Server > Integrations."
}

app_notes_rows() {
  notes_row "Login" "\`pct exec ${CT_ID} -- cat /root/stirling-pdf.creds\`. The free plan allows 5 users"
  notes_row "Settings" "in the app, then \`systemctl restart stirling-pdf\` (the app's own Restart button does not work in a JAR install)"
  notes_row "Email" "off: for invites and notices, add SMTP details in Settings > Server > Integrations"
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
