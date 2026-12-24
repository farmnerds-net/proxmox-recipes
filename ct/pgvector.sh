#!/usr/bin/env bash
#
# ct/pgvector.sh - PostgreSQL with pgvector, a database that can search embeddings.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/pgvector.sh)"
#
# From a local checkout (loads the scripts from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/pgvector.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/pgvector.sh
#
# PostgreSQL 18 and pgvector come from PostgreSQL's own apt repository, so
# 'recipe update' keeps them patched with the OS.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="PostgreSQL + pgvector"
  APP_SLUG="pgvector"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="pgvector"
  APP_DEFAULT_CORES=2
  APP_DEFAULT_RAM_MB=4096
  APP_DEFAULT_DISK_GB=32
  APP_INSTALL_SCRIPT="install/pgvector.sh"
}

app_summary_text() {
  say "  Connect:   port 5432, database and user 'vectors'; the password is in"
  say "             /root/pgvector.creds inside the container"
}

app_notes_rows() {
  notes_row "Connect" "port 5432, database and user \`vectors\`. Password: \`pct exec ${CT_ID} -- cat /root/pgvector.creds\`"
  notes_row "Access" "only from the container's own subnet; see \`/etc/postgresql/18/main/pg_hba.conf\`"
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
