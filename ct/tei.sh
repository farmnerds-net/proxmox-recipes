#!/usr/bin/env bash
#
# ct/tei.sh - Text Embeddings Inference (TEI), an embedding and reranking server.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/tei.sh)"
#
# From a local checkout (loads the scripts from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/tei.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/tei.sh
#
# TEI has no Linux binaries, so it is compiled in the container: expect the
# install to take a while. It runs on the CPU, as two services: one for
# embeddings and one for reranking search results.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="Text Embeddings Inference"
  APP_SLUG="tei"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="tei"
  APP_DEFAULT_CORES=8
  APP_DEFAULT_RAM_MB=12288
  APP_DEFAULT_DISK_GB=32
  APP_INSTALL_SCRIPT="install/tei.sh"
  APP_ENV_VARS=(TEI_EMBED_MODEL TEI_RERANK_MODEL)
  # Hugging Face model names. Preset either one to use another model.
  TEI_EMBED_MODEL=${TEI_EMBED_MODEL:-BAAI/bge-m3}
  TEI_RERANK_MODEL=${TEI_RERANK_MODEL:-BAAI/bge-reranker-base}
}

app_validate_options() {
  local re='^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
  [[ "$TEI_EMBED_MODEL" =~ $re ]]  || die "TEI_EMBED_MODEL must look like owner/name (got '$TEI_EMBED_MODEL')."
  [[ "$TEI_RERANK_MODEL" =~ $re ]] || die "TEI_RERANK_MODEL must look like owner/name (got '$TEI_RERANK_MODEL')."
}

app_settings_text() {
  printf '%s\n' \
    "Embedding: ${TEI_EMBED_MODEL}" \
    "Reranking: ${TEI_RERANK_MODEL}"
}

app_summary_text() {
  say "  Embedding: port 8080 (API docs at /docs)"
  say "  Reranking: port 8081 (API docs at /docs)"
  say "  API key:   sent as 'Authorization: Bearer <key>'. Inside the container:"
  say "             grep API_KEY /etc/tei/tei.env"
}

app_notes_rows() {
  notes_row "Embeddings" "port 8080, \`${TEI_EMBED_MODEL}\`. API docs at \`/docs\`"
  notes_row "Reranking" "port 8081, \`${TEI_RERANK_MODEL}\`. API docs at \`/docs\`"
  notes_row "API key" "sent as \`Authorization: Bearer <key>\`. Show it: \`pct exec ${CT_ID} -- grep API_KEY /etc/tei/tei.env\`"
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
