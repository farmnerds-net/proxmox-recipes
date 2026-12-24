#!/usr/bin/env bash
#
# ct/docling-trafilatura.sh - Docling Serve and Trafilatura in one
# container: documents (PDF, Office files, scans) and web pages to Markdown.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/docling-trafilatura.sh)"
#
# From a local checkout (loads the engine from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/docling-trafilatura.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/docling-trafilatura.sh
#
# Docling Serve runs from a Python virtualenv with the CPU build of PyTorch:
# a container gets no GPU. The document models are downloaded at install.
# Trafilatura is a command-line tool; the recipe adds a small HTTP API of its
# own so other machines can use it too. Both share install/docling-serve.sh
# and docs/apps/docling-serve.md with the Docling-only recipe.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="Docling Serve + Trafilatura"
  APP_SLUG="docling-serve"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="docling"
  APP_DEFAULT_CORES=4
  APP_DEFAULT_RAM_MB=8192   # two workers, each with its own copy of the models
  APP_DEFAULT_DISK_GB=24    # room for two releases side by side during updates
  APP_INSTALL_SCRIPT="install/docling-serve.sh"
  DOCLING_TRAFILATURA=yes
  APP_ENV_VARS=(DOCLING_TRAFILATURA)
}

app_summary_text() {
  say "  API docs:  /docs on the same address and port"
  say "  Web pages: Trafilatura API on port 5002 (docs at /docs), same API key"
  say "  API key:   sent as the X-Api-Key header. Inside the container:"
  say "             grep API_KEY /etc/docling-serve/docling-serve.env"
}

app_notes_rows() {
  notes_row "API docs" "\`/docs\` on the same address and port"
  notes_row "Web pages" "Trafilatura API on port 5002 (docs at \`/docs\`), same API key; or \`trafilatura -u <url>\` inside the container"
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
