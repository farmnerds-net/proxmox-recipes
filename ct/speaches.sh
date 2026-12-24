#!/usr/bin/env bash
#
# ct/speaches.sh - speaches, an OpenAI-compatible speech server: speech to
# text with faster-whisper, text to speech with Kokoro and Piper.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/speaches.sh)"
#
# From a local checkout (loads the engine from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/speaches.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/speaches.sh
#
# Runs on the CPU. One Whisper model and Kokoro are downloaded during the
# install, so both directions work right away.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="speaches"
  APP_SLUG="speaches"
  APP_DEBIAN_RELEASE=12     # not 13 yet, see install/speaches.sh
  APP_DEFAULT_HOSTNAME="speaches"
  APP_DEFAULT_CORES=4       # transcription speed depends on the cores
  APP_DEFAULT_RAM_MB=6144   # room for Whisper large-v3 as int8 plus Kokoro
  APP_DEFAULT_DISK_GB=20    # Python packages and models (large-v3 is 3 GB)
  APP_INSTALL_SCRIPT="install/speaches.sh"
}

app_summary_text() {
  say "  API:       OpenAI-compatible, base URL ends in /v1 (docs at /docs)"
  say "  Models:    whisper-1 = faster-whisper-small, tts-1 = Kokoro"
  say "  Settings:  /etc/speaches/speaches.env inside the container, then:"
  say "             systemctl restart speaches"
  say "  Login:     none: anyone who can reach port 8000 can use it. Keep it on"
  say "             a trusted network."
}

app_notes_rows() {
  notes_row "API" "OpenAI-compatible: use this address with \`/v1\` as the base URL. API docs at \`/docs\`"
  notes_row "Models" "\`whisper-1\` (faster-whisper-small), \`tts-1\` (Kokoro). Names are set in \`/etc/speaches/model_aliases.json\`"
  notes_row "Settings" "\`/etc/speaches/speaches.env\`, then \`systemctl restart speaches\`"
  notes_row "Login" "none: anyone who can reach port 8000 can use it. Keep it on a trusted network"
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
