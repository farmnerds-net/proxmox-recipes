# Overlook

[Overlook](https://bnlqn.github.io/overlook/) puts your whole homelab on
one page: what's wrong, how each area (Servers, Network, Storage, Apps) is,
and what happened today and this week. It reads the tools you already run
(Proxmox VE, Proxmox Backup Server, Gatus, Uptime Kuma, AdGuard Home,
Pi-hole, UniFi, Immich, Jellyfin, the \*arr apps and many more) and changes
nothing: it sends them only read requests, runs no checks and sends no
alerts. It has no database and no telemetry.

## Install

Run on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/overlook.sh)"
```

The recipe follows Overlook's
[Quick start](https://github.com/bnlqn/overlook#quick-start), which says
each release has a Linux binary "such as for an LXC container". It asks no
questions. It:

- finds the newest release and downloads the Linux archive for the
  container's architecture (amd64 or arm64) from GitHub
- checks it against the release's `checksums.txt`
- installs the program in `/opt/overlook`, owned by root
- creates an `overlook` system user and an empty `/etc/overlook` for the
  config, readable by that user only
- writes and starts an `overlook` systemd service (`overlook -config
  /etc/overlook/overlook.yaml -listen :8080`), locked down like upstream's
  container: no capabilities, no new privileges, a read-only file system

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 1 core                            |
| Memory  | 512 MB                            |
| Disk    | 4 GB                              |
| Network | DHCP on `vmbr0`                   |

## After install

The container's **Notes** in the Proxmox UI have a direct link to the web
UI, `http://<container-ip>:8080/`.

### 1. Set it up

With no config, the web UI shows a setup page. It asks first for a code that
Overlook writes to its log each time it starts, so that only someone who can
read the log can set it up. Inside the container (`pct enter <id>`):

```bash
journalctl -u overlook | grep -i code
```

On the setup page, pick the tools your homelab runs and give each its
address and key. Overlook tries each one. From the sources that answered, the
page makes two files: `overlook.yaml` and `.env`, which holds the keys.
Browsers drop the dot from a file's name as they save it, so `.env`
downloads as `env`.

### 2. Save the two files

Put both files in `/etc/overlook` inside the container. From the host:

```bash
pct push <id> overlook.yaml /etc/overlook/overlook.yaml
pct push <id> env /etc/overlook/.env
pct exec <id> -- chown root:overlook /etc/overlook/overlook.yaml /etc/overlook/.env
pct exec <id> -- chmod 0640 /etc/overlook/overlook.yaml /etc/overlook/.env
pct exec <id> -- systemctl restart overlook
```

The setup page, still open, turns into the page. The files are readable by
the `overlook` user only, because the config holds a key for every source.
If a source can't be read with a read-only key (AdGuard Home has no
read-only users, and Radarr's and Sonarr's keys are admin keys), Overlook
holds it anyway and only ever sends read requests.

[`overlook.example.yaml`](https://github.com/bnlqn/overlook/blob/main/overlook.example.yaml)
shows every source with comments, and a copy is in `/opt/overlook`. A
config that is there but wrong, an empty one too, stops Overlook, and the
journal says why (`journalctl -u overlook -n 30`).

### 3. No login

The page has no login: anyone who can reach port 8080 sees what Overlook
reads. It never sends a key to the browser, but it does show your homelab's
state. Keep the container on a trusted network, and don't publish port 8080
to the internet without an authenticating proxy in front of it.

The optional MCP endpoint (`mcp: true`, at `/mcp`) has no login either, and
only reads the same snapshot.

### Time zone

"Today" starts at midnight in the container's time zone. To set a different
one, inside the container run `systemctl edit overlook` and add:

```ini
[Service]
Environment=TZ=Europe/Brussels
```

### Another port

Overlook listens on port 8080. To change that, run `systemctl edit
overlook` inside the container and give `ExecStart` a new `-listen`:

```ini
[Service]
ExecStart=
ExecStart=/opt/overlook/overlook -config /etc/overlook/overlook.yaml -listen :9000
```

## Ports and config

| Port | Use    |
| ---- | ------ |
| 8080 | Web UI |

| Path | What |
| ---- | ---- |
| `/opt/overlook/overlook` | The program |
| `/opt/overlook/version` | Installed version (`recipe update` reads it) |
| `/etc/overlook/overlook.yaml` | Config: which sources fill the page |
| `/etc/overlook/.env` | The keys the config refers to as `${NAME}` |
| `/etc/overlook/icons/`, `custom.css` | Optional icons and styling, read beside the config |
| `/etc/systemd/system/overlook.service` | Service, rewritten on every update |

Overlook reads its config once, at start: after changing it, run
`systemctl restart overlook`.

## Updating

Overlook never checks for updates. Inside the container:

```bash
recipe update
```

It upgrades the OS packages, then, if there is a newer release, downloads
and checks it before stopping anything, keeps the old program as
`/opt/overlook/overlook.previous` (its version in `version.previous`),
installs the new one and waits for the page to answer. An older version is
refused. Overlook has no database, so there is no data to save: your config
is not touched.

To go back, inside the container:

```bash
systemctl stop overlook
mv /opt/overlook/overlook.previous /opt/overlook/overlook
mv /opt/overlook/version.previous /opt/overlook/version
systemctl start overlook
```

## Upstream docs

- [Quick start](https://github.com/bnlqn/overlook#quick-start)
- [Configuring](https://github.com/bnlqn/overlook#configuring) and each
  source under [Adapters](https://github.com/bnlqn/overlook#adapters)
- [SECURITY.md](https://github.com/bnlqn/overlook/blob/main/SECURITY.md),
  including how to check a release's attestation
