#!/usr/bin/env bash
#
# ct/searxng.sh - SearXNG, a privacy-respecting metasearch engine.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/searxng.sh)"
#
# From a local checkout (loads the engine from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/searxng.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/searxng.sh
#
# SearXNG runs under uWSGI from a git checkout and a Python virtualenv, with
# a local Valkey for its limiter (bot protection).

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="SearXNG"
  APP_SLUG="searxng"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="searxng"
  APP_DEFAULT_CORES=2       # one uWSGI worker per core
  APP_DEFAULT_RAM_MB=2048
  APP_DEFAULT_DISK_GB=8     # build tools, the virtualenv and the source
  APP_INSTALL_SCRIPT="install/searxng.sh"
}

app_summary_text() {
  say "  Settings:  /etc/searxng/settings.yml inside the container, then:"
  say "             service uwsgi restart searxng"
  say "  Login:     none: anyone who can reach port 8888 can search. Keep it on"
  say "             a trusted network."
}

app_notes_rows() {
  notes_row "Settings" "\`/etc/searxng/settings.yml\`, then \`service uwsgi restart searxng\`"
  notes_row "Login" "none: anyone who can reach port 8888 can search. Keep it on a trusted network"
  notes_row "Search API" "off: scripts and AI tools need the \`json\` format and a limiter pass for their IP (see docs)"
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
