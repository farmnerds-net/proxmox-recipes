#!/usr/bin/env bash
#
# ct/litellm.sh - LiteLLM, one address, set of keys and usage log for all your AI models.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/litellm.sh)"
#
# From a local checkout (loads the scripts from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/litellm.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/litellm.sh
#
# LiteLLM's proxy runs from a Python virtualenv, with PostgreSQL in the same
# container for its keys, limits and usage records.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="LiteLLM"
  APP_SLUG="litellm"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="litellm"
  APP_DEFAULT_CORES=2
  APP_DEFAULT_RAM_MB=8192   # building the web UI needs most of it
  APP_DEFAULT_DISK_GB=16
  APP_INSTALL_SCRIPT="install/litellm.sh"
}

app_summary_text() {
  say "  Login:     admin; the password is the master key in /root/litellm.creds"
  say "             inside the container"
  say "  Models:    none yet: add them in the web UI or /etc/litellm/config.yaml"
}

app_notes_rows() {
  notes_row "Login" "user \`admin\`, password = the master key: \`pct exec ${CT_ID} -- cat /root/litellm.creds\`"
  notes_row "API" "\`/v1\` on the same address and port, for any app that speaks the OpenAI API. Make each app its own key in the web UI"
  notes_row "Models" "none yet: add them in the web UI or in \`/etc/litellm/config.yaml\`"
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
