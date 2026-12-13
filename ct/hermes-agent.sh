#!/usr/bin/env bash
#
# ct/hermes-agent.sh - Hermes Agent (Nous Research): a self-improving AI agent
# with a terminal UI, a messaging gateway (Telegram, Discord, Slack, ...) and
# a browser Webapp.
#
# Run on the Proxmox VE host as root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/hermes-agent.sh)"
#
# From a local checkout (loads the engine from disk instead of GitHub):
#   RECIPES_SRC=/path/to/proxmox-recipes bash ct/hermes-agent.sh
#
# From another branch or tag on GitHub (default main):
#   RECIPES_REF=<branch> bash ct/hermes-agent.sh
#
# Hermes is installed with its own official installer, run as a dedicated
# 'hermes' user (upstream's "service user" install), and the gateway runs
# as a boot-time systemd service. The recipe asks no questions, and it does
# not need a model provider: you pick one afterwards (see the summary), so
# no API key ever travels on the pct exec command line.

set -Eeuo pipefail

# shellcheck disable=SC2034  # read by misc/build.func
{
  APP_NAME="Hermes Agent"
  APP_SLUG="hermes-agent"
  APP_DEBIAN_RELEASE=13
  APP_DEFAULT_HOSTNAME="hermes"
  APP_DEFAULT_CORES=2
  APP_DEFAULT_RAM_MB=8192   # the Webapp build peaks near 4.6 GB (killed at 4 GB); "hermes update" peaks above 3 GB; idle use is far lower
  APP_DEFAULT_DISK_GB=16    # source checkout, Python 3.14, Node.js and the Webapp build
  APP_INSTALL_SCRIPT="install/hermes-agent.sh"
}

app_summary_text() {
  say "  Web UI:    sign in with the user and password in /root/hermes-webapp-login"
  say "             (inside the container): pct exec ${CT_ID} -- cat /root/hermes-webapp-login"
  say "  Model:     not chosen yet. Pick a provider and model (API key or Nous Portal):"
  say "             pct exec ${CT_ID} -- runuser -l hermes -c 'hermes model'"
  say "  Chat apps: pct exec ${CT_ID} -- runuser -l hermes -c 'hermes gateway setup'"
  say "  Email:     only if you add the Email platform in 'hermes gateway setup'."
}

app_notes_rows() {
  notes_row "Web UI login" "user and password in \`/root/hermes-webapp-login\` inside the container; change with \`runuser -l hermes -c 'hermes webapp password'\`"
  notes_row "Model" "not chosen yet: \`pct enter ${CT_ID}\`, then \`runuser -l hermes -c 'hermes model'\`"
  notes_row "Chat apps" "\`runuser -l hermes -c 'hermes gateway setup'\`, then \`systemctl restart hermes-gateway\`"
  notes_row "Runs as" "the \`hermes\` user; data and config in \`/home/hermes/.hermes\`; service \`hermes-gateway\`"
  notes_row "Telemetry" "Hermes' optional shared metrics are switched off (\`hermes setup telemetry\` to change)"
  notes_row "Browser tools" "left out to keep the install small; add with \`hermes pm install chromium\`"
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
