#!/usr/bin/env bash
#
# ct/holyarrs.sh - HolyArrs, one app for shows, movies and music: requests,
# search, downloads, subtitles and library management.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/holyarrs.sh)"
#
# From a local checkout (loads the engine from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/holyarrs.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/holyarrs.sh
#
# HolyArrs is one Go binary, installed from the Linux download attached to
# each GitHub release. Library and download folders are bound in from the
# host afterwards (see docs/apps/holyarrs.md): the recipe never changes
# host config.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="HolyArrs"
  APP_SLUG="holyarrs"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="holyarrs"
  APP_DEFAULT_CORES=2
  APP_DEFAULT_RAM_MB=1024   # idle use is about 100 MB; upstream suggests 1 GB
  APP_DEFAULT_DISK_GB=8     # settings and data only; media lives on the host
  APP_INSTALL_SCRIPT="install/holyarrs.sh"
}

app_summary_text() {
  say "  Owner:     the first person to open the web UI becomes the owner."
  say "             Open it and make the owner account right away."
  say "  Library:   not mounted yet. Add a bind mount from the host, e.g.:"
  say "             pct set ${CT_ID} -mp0 /path/on/host,mp=/data"
  say "  Email:     alerts can go out by email; add SMTP details in HolyArrs' settings."
}

app_notes_rows() {
  notes_row "Owner" "the first visitor becomes the owner: make the account right away"
  notes_row "Library" "bind-mount it from the host: \`pct set ${CT_ID} -mp0 /path/on/host,mp=/data\`, then add \`/data/...\` folders in HolyArrs"
  notes_row "Email" "HolyArrs can send alerts by email: add SMTP details in its settings"
  notes_row "Update" "\`recipe update\` inside the container (saves your data first; old program kept as \`/opt/holyarrs/holyarrs.previous\`)"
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
