# Docling Serve

[Docling Serve](https://github.com/docling-project/docling-serve) turns
documents into Markdown, HTML, text or JSON through a web API: PDFs, Office
files, web pages, scans and images (with OCR). It has a small web UI for
trying it out.

There are two recipes:

| Recipe | What you get |
| ------ | ------------ |
| `docling-serve` | Docling Serve |
| `docling-trafilatura` | Docling Serve, plus [Trafilatura](https://trafilatura.readthedocs.io/) for pulling the main text out of web pages |

## Install

Run one of these on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/docling-serve.sh)"
```

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/docling-trafilatura.sh)"
```

They ask no questions of their own. The recipe follows Docling Serve's
[Getting started](https://github.com/docling-project/docling-serve#getting-started)
(`pip install docling-serve`). It:

- installs the newest release in a Python virtualenv, with the CPU build of
  PyTorch and two OCR engines (RapidOCR and EasyOCR); Tesseract comes from
  Debian, with English, French, German and Spanish
- downloads the default document models (layout, tables, picture
  classification, OCR), so the server never downloads models while it runs
- creates an API key
- runs it as a `docling-serve` systemd service, as its own user

`docling-trafilatura` also installs Trafilatura in a virtualenv of its own.
**Trafilatura is a command-line tool and Python library with no server**, so
the recipe adds a small HTTP API around it. That API is part of this recipe,
not of Trafilatura: report problems with it here, not upstream.

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 4 cores                           |
| Memory  | 8192 MB                           |
| Disk    | 24 GB                             |
| Network | DHCP on `vmbr0`                   |

There is no GPU support: everything runs on the CPU. More cores help with
long PDFs and scans.

## After install

The container's **Notes** in the Proxmox UI link to the web UI,
`http://<container-ip>:5001/ui/`. The API reference is at `/docs`.

### The API key

Conversions need the key in the `X-Api-Key` header. Inside the container
(`pct enter <id>`):

```bash
grep API_KEY /etc/docling-serve/docling-serve.env
```

The API has no HTTPS: keep it on a trusted network and treat the key like a
password. Both services refuse to download from private addresses, such as
other machines on your network.

### Convert a document

```bash
curl -X POST http://<container-ip>:5001/v1/convert/source \
  -H "X-Api-Key: <key>" -H "Content-Type: application/json" \
  -d '{"sources": [{"kind": "http", "url": "https://arxiv.org/pdf/2501.17887"}]}'

curl http://<container-ip>:5001/v1/convert/file \
  -H "X-Api-Key: <key>" -F files=@invoice.pdf -F to_formats=md
```

A request waits up to 10 minutes for its result (upstream's default is 2).
For anything longer, use the `/async` endpoints; see upstream's
[usage page](https://github.com/docling-project/docling-serve/blob/main/docs/usage.md).

Structured extraction (`/v1/extract`) needs the Ray engine, which this
recipe does not set up. Optional models, such as picture description, are
not downloaded either.

### Trafilatura (`docling-trafilatura` only)

From another machine, with the same API key:

```bash
curl -X POST http://<container-ip>:5002/extract \
  -H "X-Api-Key: <key>" -H "Content-Type: application/json" \
  -d '{"url": "https://example.org/article"}'
```

The answer is JSON with the page's text in `content` (Markdown by default)
and its title, author, date and site in `metadata`. Send `html` instead of
`url` for a page you already have. All options are at
`http://<container-ip>:5002/docs`.

Inside the container, the command line works too:

```bash
trafilatura -u https://example.org/article
```

To let the Trafilatura API read pages on your own network, set
`TRAFILATURA_ALLOW_PRIVATE=true` in the settings file and restart it. Anyone
with the key can then use it to reach your other machines. The command line
has no such limit.

Trafilatura does not run JavaScript, so pages that build their text in the
browser come back empty.

## Ports and config

| Port | Use |
| ---- | --- |
| 5001 | Docling Serve: API, web UI (`/ui/`) and metrics (`/metrics`, no key needed) |
| 5002 | Trafilatura API (`docling-trafilatura` only) |

| Path | What |
| ---- | ---- |
| `/etc/docling-serve/docling-serve.env` | Settings and the API key, for both services |
| `/opt/docling-serve/current` | Link to the installed release: its virtualenv and models |
| `/var/lib/docling-serve` | Working files |
| `/opt/trafilatura/current` | Link to the installed Trafilatura release |
| `/opt/trafilatura/api.py` | The recipe's Trafilatura API, rewritten on every update |

After a change to the settings, restart the service: `systemctl restart
docling-serve` (and `trafilatura-api`). Every Docling setting is described in
upstream's
[configuration page](https://github.com/docling-project/docling-serve/blob/main/docs/configuration.md).
Memory use grows with `DOCLING_SERVE_ENG_LOC_NUM_WORKERS`: each worker loads
its own copy of the models.

## Updating

Inside the container:

```bash
recipe update
```

It upgrades the OS packages, then installs a newer release beside the running
one, models included, and switches only when that is complete. If the new
release does not answer, the old one is put back. Your settings are not
changed. The previous release stays in `/opt/docling-serve` until the next
update. To go back to it by hand:

```bash
ls /opt/docling-serve
ln -sfn <old version> /opt/docling-serve/current
systemctl restart docling-serve
```

## Upstream docs

- [Docling Serve](https://github.com/docling-project/docling-serve/tree/main/docs)
- [Docling](https://docling-project.github.io/docling/)
- [Trafilatura](https://trafilatura.readthedocs.io/)
