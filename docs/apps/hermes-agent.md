# Hermes Agent

[Hermes Agent](https://github.com/NousResearch/hermes-agent) is an AI agent
from Nous Research that keeps memory and writes its own skills as it works.
You talk to it in a terminal, in a browser (the Webapp), or from chat apps
such as Telegram, Discord and Slack. It can run scheduled jobs, call tools
and MCP servers, and use almost any model provider.

## Install

Run on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/hermes-agent.sh)"
```

The recipe follows Hermes' own
[installation guide](https://hermes-agent.nousresearch.com/docs/getting-started/installation)
(its "service user" install) and
[messaging guide](https://hermes-agent.nousresearch.com/docs/user-guide/messaging).
It asks no questions. It:

- creates a `hermes` user and runs Hermes' official `install.sh` as that
  user, so the program, Python, Node.js and your data all live in
  `/home/hermes`, not in root's home. The installer is given a time limit
  and run again if it stalls, because its own downloads have none.
- leaves out the browser and computer-use tools to keep the install small
- records "No thanks" for Hermes' optional shared metrics, so nothing is
  collected or sent to Nous (change it with `hermes setup telemetry`)
- turns on the gateway's browser Webapp on port 9120 and sets a sign-in:
  user `admin` and a generated password, kept as a hash by Hermes and saved
  for you in `/root/hermes-webapp-login` inside the container
- installs `hermes-gateway` as a boot-time systemd service that runs as
  the `hermes` user

No model is chosen and no API key is asked for. Keys do not belong on the
`pct exec` command line, where other users on the host can see them.

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 2 cores                           |
| Memory  | 8 GB                              |
| Disk    | 16 GB                             |
| Network | DHCP on `vmbr0`                   |

The install takes several minutes. It builds the Webapp's browser bundle
before the service starts, and that build peaks near 4.6 GB: at 4 GB it was
killed for lack of memory. `hermes update` also peaks above 3 GB. Hermes
itself uses far less when idle, so once the install is done you can lower the
container to 2 to 4 GB (`pct set <ctid> --memory 4096`), but a later
`hermes update` rebuilds the bundle and needs the larger size again.

## After install

1. Read the Webapp login:

   ```bash
   pct exec <ctid> -- cat /root/hermes-webapp-login
   ```

2. Choose a model provider (an API key, or Nous Portal). Do this as the
   `hermes` user:

   ```bash
   pct enter <ctid>
   runuser -l hermes -c 'hermes model'
   ```

   `hermes setup --portal` logs in to Nous Portal in one step.

3. Open `http://<container ip>:9120/` and sign in. Or chat in the terminal
   with `runuser -l hermes -c hermes`.

4. For chat apps, run `runuser -l hermes -c 'hermes gateway setup'`, then
   `systemctl restart hermes-gateway`.

**Email.** Hermes sends email only if you add the Email platform in
`hermes gateway setup`; the credentials go in that wizard.

**Sign-in.** The Webapp listens on all interfaces and Hermes refuses that
without a sign-in. The bundled username and password sign-in suits a trusted
LAN or a VPN. For anything reachable from the internet, upstream recommends
Nous Portal sign-in (`hermes webapp register`) behind HTTPS. Change the
password with `runuser -l hermes -c 'hermes webapp password'`.

**Browser tools.** To add the local browser later:
`runuser -l hermes -c 'hermes pm install chromium'`. Chromium needs system
libraries that the administrator installs.

## Ports and config

| What          | Where                                                       |
| ------------- | ----------------------------------------------------------- |
| Webapp        | `9120/tcp`, sign-in required                                |
| Config, keys  | `/home/hermes/.hermes/config.yaml`, `/home/hermes/.hermes/.env` |
| Program       | `/home/hermes/.hermes/hermes-agent/`                        |
| Sessions, skills, memory | `/home/hermes/.hermes/`                          |
| Service       | `hermes-gateway` (`journalctl -u hermes-gateway`)           |
| Install log   | `/home/hermes/.hermes/logs/install.log`                     |

Back up `/home/hermes/.hermes`: it holds the config, keys, memory and skills.
Upstream also has `hermes backup` for a full backup.

## Updating

Inside the container:

```bash
recipe update
```

This updates Debian, runs `hermes update` (upstream's updater, on the stable
channel) as the `hermes` user, and restarts `hermes-gateway`.

## Upstream docs

- [Hermes Agent documentation](https://hermes-agent.nousresearch.com/docs/)
- [Installation](https://hermes-agent.nousresearch.com/docs/getting-started/installation)
- [Messaging gateway](https://hermes-agent.nousresearch.com/docs/user-guide/messaging)
- [Configuration](https://hermes-agent.nousresearch.com/docs/user-guide/configuration)
- [Security](https://hermes-agent.nousresearch.com/docs/user-guide/security)
