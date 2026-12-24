# Valkey

[Valkey](https://valkey.io/) is an in-memory store for caches, queues and
sessions. It is the open-source continuation of Redis and works with anything
that speaks the Redis protocol.

## Install

Run this on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/valkey.sh)"
```

It asks no questions of its own. The recipe:

- installs Debian's own `valkey-server` package
- creates a password, and lets other machines connect with it
- limits Valkey to 75% of the container's memory; when that is full, new
  writes get an error and nothing already stored is thrown away

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 1 core                            |
| Memory  | 1024 MB                           |
| Disk    | 4 GB                              |
| Network | DHCP on `vmbr0`                   |

## After install

Show the password, inside the container (`pct enter <id>`):

```bash
cat /root/valkey.creds
```

Then, from an app or another machine:

```text
redis://:<password>@<container-ip>:6379/0
```

The connection is not encrypted: keep it on a trusted network.

For a pure cache, let Valkey drop old entries when it is full: set
`maxmemory-policy allkeys-lru` in the config file below. Don't do that when a
job queue such as Celery uses it: jobs could disappear.

## Ports and config

| Port | What |
| ---- | ---- |
| 6379/tcp | Valkey |

Settings are in `/etc/valkey/recipe.conf`, which is read after Debian's
`/etc/valkey/valkey.conf`. After a change: `systemctl restart valkey-server`.
The data is in `/var/lib/valkey`.

## Updating

`recipe update` updates Valkey with the rest of Debian's packages.

## Upstream docs

- [Configuration](https://valkey.io/topics/valkey.conf/)
- [Eviction policies](https://valkey.io/topics/lru-cache/)
