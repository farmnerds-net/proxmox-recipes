# Forgejo

[Forgejo](https://forgejo.org/) is a Git server with a web UI: repositories,
issues, pull requests, packages and a wiki. It is a community-run
continuation of Gitea.

## Install

Run this on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/forgejo.sh)"
```

It asks no questions of its own. The recipe:

- installs the newest release from Codeberg, after checking its signature
  against Forgejo's release key
- uses SQLite, which upstream recommends for smaller servers
- creates an admin account, `forgejo-admin`, so there is no setup page
- turns sign-up off: the admin adds people. Repositories marked public can
  be read without a login
- uses the container's SSH server for Git over SSH

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 2 cores                           |
| Memory  | 2048 MB                           |
| Disk    | 32 GB                             |
| Network | DHCP on `vmbr0`                   |

## After install

The container's **Notes** in the Proxmox UI link to the web UI,
`http://<container-ip>:3000/`. Show the admin's password, inside the container
(`pct enter <id>`):

```bash
cat /root/forgejo.creds
```

Add people under **Site administration > User accounts**.

### If the container's address changes

Clone links use the address the container had at install time. Give it a fixed
address, or change `DOMAIN` and `ROOT_URL` in the config.

### Email

Forgejo sends mail for password resets and notifications, but only after you
add a [`[mailer]` section](https://forgejo.org/docs/latest/admin/setup/email/)
with your SMTP server to the config.

### Actions

Running CI jobs needs a separate
[Forgejo Runner](https://forgejo.org/docs/latest/admin/actions/), which this
recipe does not install.

## Ports and config

| Port | What |
| ---- | ---- |
| 3000/tcp | Web UI, and Git over HTTP |
| 22/tcp | Git over SSH |

Settings are in `/etc/forgejo/app.ini`. After a change:
`systemctl restart forgejo`. Repositories and the database are in
`/var/lib/forgejo`.

## Updating

`recipe update` installs the newest release, including new major versions; read
the [release notes](https://forgejo.org/releases/) for those. It first copies
the database and the old program to `/var/backups/forgejo`, and goes back to
them if the new release does not start. That is not a backup of
your repositories.

## Upstream docs

- [Installation from binary](https://forgejo.org/docs/latest/admin/installation/binary/)
- [Configuration](https://forgejo.org/docs/latest/admin/config-cheat-sheet/)
