#!/usr/bin/env bash
#
# ct/docling-serve.sh - Docling Serve, a document conversion API (PDF,
# Office files, scans and images to Markdown, HTML or JSON).
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/docling-serve.sh)"
#
# From a local checkout (loads the engine from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/docling-serve.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/docling-serve.sh
#
# Docling Serve runs from a Python virtualenv with the CPU build of PyTorch:
# a container gets no GPU. The document models are downloaded at install.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="Docling Serve"
  APP_SLUG="docling-serve"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="docling"
  APP_DEFAULT_CORES=4
  APP_DEFAULT_RAM_MB=8192   # two workers, each with its own copy of the models
  APP_DEFAULT_DISK_GB=24    # room for two releases side by side during updates
  APP_INSTALL_SCRIPT="install/docling-serve.sh"
}

app_summary_text() {
  say "  API docs:  /docs on the same address and port"
  say "  API key:   sent as the X-Api-Key header. Inside the container:"
  say "             grep API_KEY /etc/docling-serve/docling-serve.env"
}

app_notes_rows() {
  notes_row "API docs" "\`/docs\` on the same address and port"
  notes_row "API key" "sent as the \`X-Api-Key\` header. Show it: \`pct exec ${CT_ID} -- grep API_KEY /etc/docling-serve/docling-serve.env\`"
  notes_row "Settings" "\`/etc/docling-serve/docling-serve.env\`, then \`systemctl restart docling-serve\`"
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
