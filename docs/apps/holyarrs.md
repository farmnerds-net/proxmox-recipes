# HolyArrs

[HolyArrs](https://holyarrs.com/) is one self-hosted app for your shows,
movies and music. You browse like a streaming app and ask for a title.
HolyArrs searches your sources, picks the best release by your rules, sends
it to your downloader, finds subtitles and files it in your library. It
replaces the Sonarr, Radarr, Lidarr, Prowlarr, Bazarr and Overseerr set,
and can import settings from them.

## Install

Run on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/holyarrs.sh)"
```

The recipe follows HolyArrs' own guide for running without Docker in a
Proxmox container
([Proxmox container](https://github.com/HolyArrs/HolyArrs/blob/main/docs/run/proxmox.md),
[Portable build](https://github.com/HolyArrs/HolyArrs/blob/main/docs/run/portable.md)).
It asks no questions. It:

- finds the newest release and downloads the plain Linux archive for the
  container's architecture (amd64, arm64 or armv7) from GitHub
- checks it against the release's `SHA256SUMS`
- installs the program in `/opt/holyarrs`, owned by root
- creates a `holyarrs` system user, who owns the data in `/var/lib/holyarrs`
- writes and starts a `holyarrs` systemd service that restarts itself. A
  restart from the app and a backup restore both exit and expect that.

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 2 cores                           |
| Memory  | 1 GB (idle use is about 100 MB)   |
| Disk    | 8 GB (settings and data only)     |
| Network | DHCP on `vmbr0`                   |

## After install

The container's **Notes** in the Proxmox UI have a direct link to the web
UI, `http://<container-ip>:6262/`.

### 1. Make the owner account

The first person to open the web UI becomes the owner. Open it right away
and make the account, then follow the short setup (folders, a downloader and
a Source).

### 2. Give the container your library

The recipe does not change host config, so it does not mount your media or
downloads. Add a bind mount from the host:

```bash
pct set <id> -mp0 /path/on/host,mp=/data
pct reboot <id>
```

Then add library folders in HolyArrs by their full path, such as
`/data/media/movies`. Keep downloads and media under the same mount so files
move instead of being copied.

The container is unprivileged, so the `holyarrs` user inside it is a
different number on the host: 100000 plus its number inside. Find it:

```bash
pct exec <id> -- id holyarrs
```

If that prints `uid=999(holyarrs) gid=999(holyarrs)`, give the folder to
`100999:100999` on the host:

```bash
chown -R 100999:100999 /path/on/host
```

### 3. Email

HolyArrs can send alerts by email (as well as Discord, Telegram, ntfy,
Gotify, Pushover or a webhook). Add your SMTP details in its settings if you
want that. Nothing is sent until you do.

### 4. Metadata server

By default each install gets titles, artwork and charts from a metadata
server the HolyArrs project runs, so it needs no API keys. That means your
install talks to that server. HolyArrs lets you use your own keys or server
instead; see its
[environment variables](https://github.com/HolyArrs/HolyArrs/blob/main/docs/reference/env-vars.md).

### Another port

Every update writes the service file again, so put your own settings in a
drop-in. Inside the container:

```bash
systemctl edit holyarrs
```

Add these lines, save, then `systemctl restart holyarrs`:

```ini
[Service]
Environment=HOLYARRS_PORT=8080
```

## Ports and config

| Port | Use    |
| ---- | ------ |
| 6262 | Web UI |

| Path | What |
| ---- | ---- |
| `/opt/holyarrs/holyarrs` | The program |
| `/opt/holyarrs/version` | Installed version (`recipe update` reads it) |
| `/var/lib/holyarrs/` | Database, settings and the master key that locks stored passwords. Keep a copy of the key |
| `/var/backups/holyarrs/` | Copies of the data made before each update (newest two kept) |
| `/etc/systemd/system/holyarrs.service` | Service, rewritten on every update |

## Updating

HolyArrs tells you when a new version is out and never installs it by
itself. Inside the container:

```bash
recipe update
```

It upgrades the OS packages, then, if there is a newer release, downloads it
and checks it before stopping anything. It then stops HolyArrs, saves the data
(without the picture cache, logs and HolyArrs' own backups) to
`/var/backups/holyarrs`, keeps the old program as
`/opt/holyarrs/holyarrs.previous`, installs the new one and waits for
HolyArrs to be ready. An older version is refused.

### Going back

Never start an older program on data a newer one changed. To go back,
inside the container (use the name of your saved copy):

```bash
systemctl stop holyarrs
mv /var/lib/holyarrs /var/lib/holyarrs.newer
tar -xzf /var/backups/holyarrs/config-before-<version>-<time>.tar.gz -C /var/lib
mv /opt/holyarrs/holyarrs.previous /opt/holyarrs/holyarrs
mv /opt/holyarrs/version.previous /opt/holyarrs/version
systemctl start holyarrs
```

The newer data stays in `/var/lib/holyarrs.newer` until you delete it. If the
app shows its go-back page, the one-time code is in
`journalctl -u holyarrs`.

## Upstream docs

- [Proxmox container (no Docker)](https://github.com/HolyArrs/HolyArrs/blob/main/docs/run/proxmox.md)
- [Portable build](https://github.com/HolyArrs/HolyArrs/blob/main/docs/run/portable.md)
- [Updates](https://github.com/HolyArrs/HolyArrs/blob/main/docs/run/updates.md)
- [Environment variables](https://github.com/HolyArrs/HolyArrs/blob/main/docs/reference/env-vars.md)
