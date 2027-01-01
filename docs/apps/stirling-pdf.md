# Stirling PDF

[Stirling PDF](https://www.stirling.com/) is a web app for PDF files: merge,
split, convert to and from Office formats, OCR scans, compress, sign, redact
and more. Files are worked on in your own container.

## Install

Run on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/stirling-pdf.sh)"
```

The recipe follows Stirling PDF's own guide for running without Docker
([Install with Java (JAR)](https://docs.stirlingpdf.com/Server/Install/JAR)).
It asks no questions. It:

- installs Java 25, Tesseract, OCRmyPDF, Ghostscript, QPDF and Poppler from
  Debian, and the `pdf2image` Python module from PyPI (Debian has no package)
- downloads `Stirling-PDF-with-login.jar` of the newest release and checks it
  against the SHA-256 GitHub lists for it
- makes an admin account with its own random password, instead of the
  well-known default one
- runs it as its own `stirlingpdf` user in a `stirling-pdf` systemd service

## Defaults

| Setting | Value                                         |
| ------- | --------------------------------------------- |
| OS      | Debian 13, unprivileged container             |
| CPU     | 4 cores                                       |
| Memory  | 4 GB (upstream's size for 1 to 10 users)      |
| Disk    | 16 GB                                         |
| Network | DHCP on `vmbr0`                               |

Java gets half of the container's memory, the rest is for OCR and the other
tools. Change the container's memory and restart it, and Java follows.

## After install

The container's **Notes** in the Proxmox UI have a direct link to the web
UI, `http://<container-ip>:8080/`. Show the admin login from the host:

```bash
pct exec <id> -- cat /root/stirling-pdf.creds
```

If you change the password in the app, that file does not follow.

### Things to know

- **Licence and limits.** The core is MIT licensed. The login part is under
  Stirling PDF's own licence: the free plan allows 5 users, and an unlinked
  server allows 1,000 API credits. See
  [Licences](https://docs.stirlingpdf.com/Server/Licensing/Plans-and-Licences).
- **Usage data** to Stirling is turned off in `/etc/stirling-pdf.env`.
- **Email** is off. For invites and notices, add SMTP details in
  **Settings > Server > Integrations**.
- **Restart Now** in the app does not work, because the releases do not come
  with the helper it needs. Use `systemctl restart stirling-pdf`.
- **Off by default:** PDF to CBR (needs the non-free `rar`), AI form
  detection (needs a model file) and URL to PDF.

### More OCR languages

English is installed. For another one, inside the container:

```bash
apt install tesseract-ocr-spa
systemctl restart stirling-pdf
```

`apt search tesseract-ocr-` lists them.

### Another port

Change `SERVER_PORT` in `/etc/stirling-pdf.env`, then
`systemctl restart stirling-pdf`. Settings in that file win over the app's.

## Ports and config

| Port | Use            |
| ---- | -------------- |
| 8080 | Web UI and API |

| Path | What |
| ---- | ---- |
| `/var/lib/stirling-pdf/configs/` | Settings, database and keys. Back this up |
| `/var/lib/stirling-pdf/storage/` | Files users save on the server, if that is turned on |
| `/etc/stirling-pdf.env` | Settings that win over the app's own |
| `/opt/stirling-pdf/` | The program, its start script and version |
| `/var/backups/stirling-pdf/` | Copies of `configs/` made before each update (newest two kept) |
| `/root/stirling-pdf.creds` | The first admin login |

## Updating

Inside the container:

```bash
recipe update
```

It upgrades the OS packages, then, if there is a newer release, downloads and
checks it before stopping anything, saves `configs/` and replaces the program.
If the new version does not start, the old one goes back together with the
saved settings. The settings the new version left behind are then in
`/var/lib/stirling-pdf/configs.failed`.

## Upstream docs

- [Install with Java (JAR)](https://docs.stirlingpdf.com/Server/Install/JAR)
- [Configuration](https://docs.stirlingpdf.com/Server/Configuration)
- [Sign-in and security](https://docs.stirlingpdf.com/Server/Security/Sign-in-and-Security)
- [OCR languages](https://docs.stirlingpdf.com/Server/Operations/OCR-Languages)
