# SearXNG

[SearXNG](https://docs.searxng.org/) is a metasearch engine: it sends your
search to many search engines at once and shows the combined results,
without profiling you or passing your browser's details on. It has no
accounts and no telemetry.

## Install

Run on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/searxng.sh)"
```

The recipe follows SearXNG's
[Step by step installation](https://docs.searxng.org/admin/installation-searxng.html).
It asks no questions. It:

- installs the Debian packages upstream lists, plus Debian's Valkey for the
  limiter (bot protection)
- creates a `searxng` system user and downloads SearXNG from GitHub into
  `/usr/local/searxng`
- installs its Python packages in a virtualenv
- copies upstream's settings template to `/etc/searxng/settings.yml` with
  its own random secret key
- runs it under Debian's uWSGI with upstream's `searxng.ini`, in the variant
  that serves HTTP itself, on port 8888

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 2 cores (one uWSGI worker each)   |
| Memory  | 2048 MB                           |
| Disk    | 8 GB                              |
| Network | DHCP on `vmbr0`                   |

## After install

The container's **Notes** in the Proxmox UI have a direct link to the web
UI, `http://<container-ip>:8888/`. It works right away. There is no login:
anyone who can reach port 8888 can search, so keep it on a trusted network.

To make it your browser's search engine, open the page and add it from the
address bar, or add `http://<container-ip>:8888/search?q=%s` by hand.

### Settings

Settings are in `/etc/searxng/settings.yml`. Anything not in the file uses
SearXNG's default ([all settings](https://docs.searxng.org/admin/settings/index.html)).
After a change, inside the container (`pct enter <id>`):

```bash
service uwsgi restart searxng
```

Upstream's template sets `safe_search: 2` (strict). Use `1` for moderate or
`0` for off; each person can also change it on the Preferences page.

### Wikipedia, Wikidata and OpenStreetMap

These stay off until you give a contact address, because their usage
policies ask for one. SearXNG sends it to them with each request and links
it at the bottom of every page, so pick one you are happy to share:

```yaml
general:
  contact_url: "https://example.com/contact"
```

### Search API for scripts and AI tools

Out of the box, the API is off (`403`) and the limiter turns away anything
that isn't a browser (`429`). To let something on your network use it:

1. Add `json` under `formats` in `/etc/searxng/settings.yml`:

   ```yaml
   search:
     formats:
       - html
       - json
   ```

2. Create `/etc/searxng/limiter.toml` with the addresses to let through:

   ```toml
   [botdetection.ip_lists]
   pass_ip = [
     '192.168.1.50/32',
   ]
   ```

3. Restart: `service uwsgi restart searxng`

Then `http://<container-ip>:8888/search?q=debian&format=json` works from
that address.

### Behind a reverse proxy

Set `server.base_url` in `settings.yml` to the public address, and add the
proxy's address to `trusted_proxies` under `[botdetection]` in
`limiter.toml`. Without that, the limiter sees every visitor as the proxy.
See [Limiter](https://docs.searxng.org/admin/searx.limiter.html).

## Ports and config

| Port | Use |
| ---- | --- |
| 8888 | Web UI |
| 6379 | Valkey, on 127.0.0.1 only |

| Path | What |
| ---- | ---- |
| `/etc/searxng/settings.yml` | Settings, with the secret key |
| `/etc/searxng/limiter.toml` | Limiter settings (optional, not created) |
| `/etc/uwsgi/apps-available/searxng.ini` | uWSGI: port, workers and threads |
| `/usr/local/searxng/searxng-src` | The program (git checkout) |
| `/usr/local/searxng/searx-pyenv` | Its Python virtualenv |
| `/var/log/uwsgi/app/searxng.log` | Log. Searches are not logged |

## Updating

Search engines change often, and an old SearXNG slowly loses results, so
update it regularly. Inside the container:

```bash
recipe update
```

SearXNG is a
[rolling release](https://docs.searxng.org/admin/update-searxng.html): every
change upstream is a release, and the version is a date plus a commit. The
update upgrades the OS packages, then moves to the newest version and checks
that it answers. If it doesn't, the update goes back to the version you had.
Your settings are not touched. Changes made inside `searxng-src` are lost.

## Upstream docs

- [Administrator documentation](https://docs.searxng.org/admin/index.html)
- [Settings](https://docs.searxng.org/admin/settings/index.html)
- [Search API](https://docs.searxng.org/dev/search_api.html)
