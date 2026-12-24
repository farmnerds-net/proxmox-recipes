# shellcheck shell=bash
#
# install/docling-serve.sh - Docling Serve, a document conversion API.
#
# Runs inside the container, sourced by misc/install.func. Follows Docling
# Serve's official documentation:
#
#   Install:  https://github.com/docling-project/docling-serve#getting-started
#             ("Using the python package": pip install docling-serve, then
#             docling-serve run). The rapidocr and easyocr extras are the
#             package's own. PyTorch comes from PyTorch's CPU index
#             (https://pytorch.org/get-started/locally/): the default Linux
#             build brings several GB of CUDA files that a container
#             without a GPU can't use.
#   Models:   https://github.com/docling-project/docling-serve/blob/main/docs/models.md
#             ('docling-tools models download' into
#             DOCLING_SERVE_ARTIFACTS_PATH; with that path set, the server
#             never downloads models while it runs)
#   Settings: https://github.com/docling-project/docling-serve/blob/main/docs/configuration.md
#             (environment variables)
#
# With DOCLING_TRAFILATURA=yes (set by ct/docling-trafilatura.sh) it also
# installs Trafilatura, which pulls the main text out of web pages:
#
#   Install:  https://trafilatura.readthedocs.io/en/latest/installation.html
#             ('pip install trafilatura[all]', in a virtualenv of its own: 'all' has
#             the language detector and faster, more tolerant downloads)
#   API:      Trafilatura is a command-line tool and a Python library with no
#             server, so tf_write_api below adds a small one. It is this
#             recipe's own code, not part of Trafilatura, and calls only the
#             documented Python functions:
#             https://trafilatura.readthedocs.io/en/latest/corefunctions.html
#
# Each release has its own folder with its own virtualenv and models, and
# 'current' links to the one in use. An update is complete before the
# service switches to it, and going back is moving the link.

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="5001/tcp (API and web UI)"
  APP_CONFIG="/etc/docling-serve/docling-serve.env (settings and the API key)"
}

DS_TORCH_INDEX="https://download.pytorch.org/whl/cpu"
DS_DIR="/opt/docling-serve"
DS_CURRENT="${DS_DIR}/current"
DS_ENV="/etc/docling-serve/docling-serve.env"
DS_UNIT="/etc/systemd/system/docling-serve.service"
DS_STATE="/var/lib/docling-serve"
DS_USER="docling"
DS_PORT=5001
DS_MODELS=(layout tableformer picture_classifier rapidocr easyocr)

TF_DIR="/opt/trafilatura"
TF_CURRENT="${TF_DIR}/current"
TF_API="${TF_DIR}/api.py"
TF_UNIT="/etc/systemd/system/trafilatura-api.service"
TF_PORT=5002

tf_wanted() { [[ "${DOCLING_TRAFILATURA:-no}" == yes || -d "$TF_DIR" ]]; }

if tf_wanted; then
  APP_PORTS="5001/tcp (Docling API and web UI), 5002/tcp (Trafilatura API)"
fi

app_install() {
  local ver
  ds_install_packages
  ver=$(pypi_latest docling-serve)
  ds_ensure_user
  ds_build_release "$ver" || fail "Could not install Docling Serve ${ver}."
  link_release "$DS_CURRENT" "$ver"
  ds_write_env
  ds_write_unit
  step "Starting Docling Serve"
  systemctl daemon-reload
  systemctl enable docling-serve >/dev/null 2>&1
  systemctl restart docling-serve ||
    fail "Docling Serve did not start; see: journalctl -u docling-serve -n 50"
  ds_wait_ready || fail "Docling Serve did not answer on port $(ds_port); see: journalctl -u docling-serve -n 50"
  if tf_wanted; then tf_install; fi
}

app_update() {
  ds_update
  if tf_wanted; then tf_update; fi
}

ds_update() {
  local new cur
  cur=$(app_version) ||
    fail "Cannot read the installed version from ${DS_CURRENT}, so nothing was changed."
  new=$(pypi_latest docling-serve)
  if [[ "$new" == "$cur" ]]; then
    msg "Docling Serve ${cur} is already the latest release."
    return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$new" "$cur" | sort -V | head -n 1)" == "$new" ]]; then
    fail "The newest release (${new}) is older than the installed ${cur}; not downgrading."
  fi

  ds_install_packages
  ds_build_release "$new" || {
    rm -rf -- "${DS_DIR:?}/${new}"
    fail "Could not install Docling Serve ${new}; ${cur} is still running, unchanged."
  }
  step "Switching Docling Serve ${cur} -> ${new}"
  link_release "$DS_CURRENT" "$new"
  ds_write_unit
  systemctl daemon-reload
  if systemctl restart docling-serve && ds_wait_ready; then
    remove_old "$DS_DIR" "$new" "$cur"
    msg "Docling Serve is now ${new}. Your settings were not changed."
    return 0
  fi

  journalctl -u docling-serve -n 30 --no-pager >&2 || true
  warn "Docling Serve ${new} does not work here; going back to ${cur}."
  link_release "$DS_CURRENT" "$cur"
  if ! systemctl restart docling-serve || ! ds_wait_ready; then
    fail "Going back failed too; see: journalctl -u docling-serve -n 50"
  fi
  rm -rf -- "${DS_DIR:?}/${new}"
  fail "Docling Serve was not updated; ${cur} is running again."
}

app_web() {
  printf 'http %s /ui/\n' "$(ds_port)"
}

app_version() {
  current_release "$DS_CURRENT"
}

# ---- helpers ----------------------------------------------------------------

current_release() {   # <link>
  local target
  target=$(readlink "$1") || return 1
  [[ "$target" =~ ^[0-9]+(\.[0-9]+)+$ ]] || return 1
  printf '%s' "$target"
}

# Tesseract is an OCR engine a request can ask for; the libraries are the
# ones upstream's own image installs (os-packages.txt) under Debian's names.
# English, French, German and Spanish are what Docling asks Tesseract for when
# a request names no language; it fails if one of them is missing.
ds_install_packages() {
  step "Installing Docling Serve's packages"
  apt_quiet install --no-install-recommends \
    python3-venv openssl \
    tesseract-ocr tesseract-ocr-osd \
    tesseract-ocr-eng tesseract-ocr-fra tesseract-ocr-deu tesseract-ocr-spa \
    libgl1 libglib2.0-0t64 libatomic1 libgomp1 fonts-dejavu-core
}

pypi_latest() {   # <package>
  local v url="https://pypi.org/pypi/$1/json"
  v=$(curl -fsSL --retry 2 --max-time 30 "$url" |
    python3 -I -c 'import json, sys; print(json.load(sys.stdin)["info"]["version"])') ||
    fail "Could not read the newest version from ${url}."
  [[ "$v" =~ ^[0-9]+(\.[0-9]+)+$ ]] || fail "'${v}' from ${url} is not a release version."
  printf '%s' "$v"
}

# Root owns the program and the models; the service user only reads them.
ds_ensure_user() {
  if ! getent passwd "$DS_USER" >/dev/null; then
    useradd --system --user-group --no-create-home --home-dir "$DS_STATE" \
      --shell /usr/sbin/nologin "$DS_USER"
  fi
  install -d -m 0755 "$DS_DIR"
}

# Every step is chained: this runs as a condition, where 'set -e' is off.
ds_build_release() {   # <version>
  local v=$1 dir="${DS_DIR}/$1"
  # /tmp can be in memory, too small for the wheels; /var/tmp is on disk.
  local -x TMPDIR=/var/tmp PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1
  local -x PIP_ROOT_USER_ACTION=ignore HF_HUB_DISABLE_TELEMETRY=1 DO_NOT_TRACK=1
  local -x HF_HUB_DOWNLOAD_TIMEOUT=90 HF_HUB_ETAG_TIMEOUT=90 HF_HOME="${dir}/hf-cache"
  rm -rf -- "$dir"
  step "Installing PyTorch (CPU build)"
  python3 -m venv "${dir}/venv" &&
    "${dir}/venv/bin/pip" install --quiet --upgrade pip &&
    "${dir}/venv/bin/pip" install --quiet --index-url "$DS_TORCH_INDEX" torch torchvision ||
    return 1
  step "Installing Docling Serve ${v}"
  "${dir}/venv/bin/pip" install --quiet "docling-serve[rapidocr,easyocr]==${v}" || return 1
  "${dir}/venv/bin/python" -c 'import sys, torch; sys.exit("+cpu" not in torch.__version__)' || {
    warn "PyTorch's CPU build was replaced by another one."
    return 1
  }
  step "Downloading the document models"
  "${dir}/venv/bin/docling-tools" models download -o "${dir}/models" "${DS_MODELS[@]}" &&
    rm -rf -- "${dir}/hf-cache" &&
    chmod -R a+rX "$dir"
}

link_release() {   # <link> <version>
  ln -sfn "$2" "$1.new" && mv -Tf "$1.new" "$1"
}

remove_old() {   # <folder> <version to keep>...
  local d keep dir=$1
  shift
  for d in "$dir"/[0-9]*; do
    [[ -d "$d" ]] || continue
    for keep in "$@"; do
      if [[ "${d##*/}" == "$keep" ]]; then continue 2; fi
    done
    rm -rf -- "$d"
  done
}

# Written once: after that it belongs to the user. systemd reads it as root,
# so nobody else needs to see the key.
ds_write_env() {
  local key
  if [[ -e "$DS_ENV" ]]; then return 0; fi
  step "Writing ${DS_ENV}"
  key=$(openssl rand -hex 32)
  install -d -m 0755 "${DS_ENV%/*}"
  install -m 0600 /dev/null "$DS_ENV"
  cat >"$DS_ENV" <<CONF
# Docling Serve settings, written once by proxmox-recipes. Updates leave this
# file alone. Every setting is described in
#   https://github.com/docling-project/docling-serve/blob/main/docs/configuration.md
# After a change: systemctl restart docling-serve

# Every conversion request must send this in the X-Api-Key header. Remove the
# line to run without a key.
DOCLING_SERVE_API_KEY=${key}

UVICORN_PORT=${DS_PORT}

# The web UI at /ui/.
DOCLING_SERVE_ENABLE_UI=true

# Seconds a non-async request may wait for its result. Upstream's 120 is
# short for long documents on a CPU.
DOCLING_SERVE_MAX_SYNC_WAIT=600

# Documents converted at the same time, and CPU threads for each. Each worker
# loads its own copy of the models.
DOCLING_SERVE_ENG_LOC_NUM_WORKERS=2
OMP_NUM_THREADS=4
CONF
}

ds_write_unit() {
  cat >"$DS_UNIT" <<UNIT
# Written by proxmox-recipes. Every update writes this file again: change
# settings in ${DS_ENV}, or use 'systemctl edit docling-serve'.
[Unit]
Description=Docling Serve
After=network-online.target
Wants=network-online.target

[Service]
User=${DS_USER}
Group=${DS_USER}
StateDirectory=docling-serve
StateDirectoryMode=0750
WorkingDirectory=${DS_STATE}
Environment=HOME=${DS_STATE}
Environment=TMPDIR=${DS_STATE}
Environment=DOCLING_SERVE_ARTIFACTS_PATH=${DS_CURRENT}/models
Environment=TESSDATA_PREFIX=/usr/share/tesseract-ocr/5/tessdata
# No usage reports from the libraries Docling Serve brings in.
Environment=HF_HUB_DISABLE_TELEMETRY=1 DO_NOT_TRACK=1 RAY_USAGE_STATS_ENABLED=0
EnvironmentFile=${DS_ENV}
ExecStart=${DS_CURRENT}/venv/bin/docling-serve run
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT
}

ds_port() {
  local port
  port=$(sed -n 's/^UVICORN_PORT=["'\'']\{0,1\}\([0-9]\{1,5\}\).*/\1/p' "$DS_ENV" 2>/dev/null | tail -n 1)
  printf '%s' "${port:-$DS_PORT}"
}

# The models load before the server answers.
ds_wait_ready() {
  wait_url "Docling Serve" "http://127.0.0.1:$(ds_port)/ready"
}

wait_url() {   # <name> <url>
  local i
  step "Waiting for $1 at $2"
  for (( i = 0; i < 150; i++ )); do
    if curl -fs -o /dev/null --max-time 5 "$2"; then
      return 0
    fi
    sleep 2
  done
  return 1
}

# ---- Trafilatura ------------------------------------------------------------

tf_install() {
  local ver
  ver=$(pypi_latest trafilatura)
  install -d -m 0755 "$TF_DIR"
  tf_build_release "$ver" || fail "Could not install Trafilatura ${ver}."
  link_release "$TF_CURRENT" "$ver"
  ln -sfn "${TF_CURRENT}/venv/bin/trafilatura" /usr/local/bin/trafilatura
  if ! grep -q '^TRAFILATURA_API_PORT=' "$DS_ENV"; then
    cat >>"$DS_ENV" <<CONF

# The Trafilatura API. It takes the same API key as Docling Serve.
# After a change: systemctl restart trafilatura-api
TRAFILATURA_API_PORT=${TF_PORT}

# Set to true to let it fetch pages from private addresses (your own network).
TRAFILATURA_ALLOW_PRIVATE=false
CONF
  fi
  tf_write_api
  tf_write_unit
  step "Starting the Trafilatura API"
  systemctl daemon-reload
  systemctl enable trafilatura-api >/dev/null 2>&1
  tf_restart || fail "The Trafilatura API did not start; see: journalctl -u trafilatura-api -n 50"
}

tf_update() {
  local new cur
  cur=$(current_release "$TF_CURRENT") ||
    fail "Cannot read the installed version from ${TF_CURRENT}, so Trafilatura was not changed."
  new=$(pypi_latest trafilatura)
  # Rebuilt only for a newer release; the API and unit are always rewritten.
  if [[ "$new" != "$cur" && "$(printf '%s\n%s\n' "$new" "$cur" | sort -V | tail -n 1)" == "$new" ]]; then
    tf_build_release "$new" || {
      rm -rf -- "${TF_DIR:?}/${new}"
      fail "Could not install Trafilatura ${new}; ${cur} is still running, unchanged."
    }
  else
    msg "Trafilatura ${cur} is already the latest release."
    new=$cur
  fi
  link_release "$TF_CURRENT" "$new"
  tf_write_api
  tf_write_unit
  systemctl daemon-reload
  if tf_restart; then
    remove_old "$TF_DIR" "$new" "$cur"
    msg "Trafilatura is ${new}."
    return 0
  fi
  journalctl -u trafilatura-api -n 30 --no-pager >&2 || true
  [[ "$new" != "$cur" ]] || fail "The Trafilatura API did not start again."
  link_release "$TF_CURRENT" "$cur"
  tf_restart || fail "Going back to Trafilatura ${cur} failed too; see: journalctl -u trafilatura-api -n 50"
  rm -rf -- "${TF_DIR:?}/${new}"
  fail "Trafilatura was not updated; ${cur} is running again."
}

tf_build_release() {   # <version>
  local v=$1 dir="${TF_DIR}/$1"
  local -x TMPDIR=/var/tmp PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1
  local -x PIP_ROOT_USER_ACTION=ignore
  rm -rf -- "$dir"
  step "Installing Trafilatura ${v}"
  python3 -m venv "${dir}/venv" &&
    "${dir}/venv/bin/pip" install --quiet --upgrade pip &&
    "${dir}/venv/bin/pip" install --quiet "trafilatura[all]==${v}" fastapi uvicorn &&
    chmod -R a+rX "$dir"
}

tf_restart() {
  local port
  port=$(sed -n 's/^TRAFILATURA_API_PORT=\([0-9]\{1,5\}\).*/\1/p' "$DS_ENV" | tail -n 1)
  systemctl restart trafilatura-api &&
    wait_url "the Trafilatura API" "http://127.0.0.1:${port:-$TF_PORT}/health"
}

tf_write_api() {
  cat >"$TF_API" <<'PYTHON'
"""A small HTTP API around Trafilatura.

Written by proxmox-recipes; not part of Trafilatura. Updates rewrite it.
"""
import io
import ipaddress
import os
import re
import secrets
import socket
from typing import Literal, Optional

import pycurl
import trafilatura
from trafilatura.utils import detect_encoding
import uvicorn
from fastapi import Depends, FastAPI, HTTPException, Security
from fastapi.security import APIKeyHeader
from pydantic import BaseModel, Field, model_validator

API_KEY = os.environ.get("DOCLING_SERVE_API_KEY", "")
PORT = int(os.environ.get("TRAFILATURA_API_PORT") or 5002)
ALLOW_PRIVATE = os.environ.get("TRAFILATURA_ALLOW_PRIVATE", "").lower() in ("1", "true", "yes")
MAX_BYTES = 20_000_000
# Only encodings web pages use: Python has others that are very slow to decode.
WEB_ENCODING = re.compile(
    r"utf-?8|utf-?16(-?[lb]e)?|us-ascii|iso-?8859-\d{1,2}|latin-?1|windows-\d{3,4}|cp\d{3,4}"
    r"|shift[_-]jis|euc-(jp|kr)|iso-2022-jp|gb2312|gbk|gb18030|big5(-hkscs)?|koi8-[ru]"
)

app = FastAPI(
    title="Trafilatura API",
    version=trafilatura.__version__,
    description="Main text and metadata of a web page. Same API key as Docling Serve.",
)
key_header = APIKeyHeader(name="X-Api-Key", auto_error=False)


def check_key(key: Optional[str] = Security(key_header)) -> None:
    if API_KEY and not secrets.compare_digest((key or "").encode(), API_KEY.encode()):
        raise HTTPException(401, "Missing or wrong X-Api-Key header.")


def is_public(address: str) -> bool:
    ip = ipaddress.ip_address(address)
    return ip.is_global and not ip.is_multicast


def decode(data: bytes, content_type: Optional[str]) -> str:
    """Bytes to text. Trafilatura would unpack compressed bytes without a
    size limit, so it only ever gets text."""
    guesses = detect_encoding(data)
    if "charset=" in (content_type or "").lower():
        guesses.insert(0, content_type.lower().split("charset=")[1].split(";")[0].strip(" \"'"))
    for name in guesses:
        if not WEB_ENCODING.fullmatch(name.replace("_", "-")):
            continue
        try:
            return data.decode(name)
        except (LookupError, UnicodeError):
            pass
    return data.decode("utf-8", "replace")


def fetch(url: str) -> str:
    """Download a page, refusing private addresses unless they are allowed.

    The check is on the address each connection really goes to, so redirects
    and DNS answers that change cannot get around it. IPv4 only: machines on
    the local network can have public IPv6 addresses.
    """
    body = io.BytesIO()
    refused = []

    def open_socket(purpose, address):
        family, kind, protocol, target = address
        if not ALLOW_PRIVATE and (family != socket.AF_INET or not is_public(target[0])):
            refused.append(target[0])
            return pycurl.SOCKET_BAD
        return socket.socket(family, kind, protocol)

    def write(data):
        if body.tell() + len(data) > MAX_BYTES:
            return 0  # tells curl to stop
        return body.write(data)

    curl = pycurl.Curl()
    try:
        curl.setopt(pycurl.URL, url.encode())
        curl.setopt(pycurl.PROTOCOLS, pycurl.PROTO_HTTP | pycurl.PROTO_HTTPS)
        curl.setopt(pycurl.REDIR_PROTOCOLS, pycurl.PROTO_HTTP | pycurl.PROTO_HTTPS)
        curl.setopt(pycurl.PROXY, "")
        curl.setopt(pycurl.FOLLOWLOCATION, True)
        curl.setopt(pycurl.MAXREDIRS, 5)
        curl.setopt(pycurl.CONNECTTIMEOUT, 10)
        curl.setopt(pycurl.TIMEOUT, 60)
        curl.setopt(pycurl.NOSIGNAL, True)
        curl.setopt(pycurl.FAILONERROR, True)
        curl.setopt(pycurl.ACCEPT_ENCODING, "")
        curl.setopt(pycurl.USERAGENT, f"trafilatura/{trafilatura.__version__}")
        curl.setopt(pycurl.OPENSOCKETFUNCTION, open_socket)
        curl.setopt(pycurl.WRITEFUNCTION, write)
        if not ALLOW_PRIVATE:
            curl.setopt(pycurl.IPRESOLVE, pycurl.IPRESOLVE_V4)
        curl.perform()
        content_type = curl.getinfo(pycurl.CONTENT_TYPE)
    except pycurl.error as error:
        if refused:
            raise HTTPException(403, "That address is on a private network (see TRAFILATURA_ALLOW_PRIVATE).")
        raise HTTPException(502, f"Could not download the page: {error.args[1]}")
    finally:
        curl.close()
    return decode(body.getvalue(), content_type)


class ExtractRequest(BaseModel):
    url: Optional[str] = Field(None, description="Page to download (http or https).")
    html: Optional[str] = Field(None, description="HTML to use instead of downloading url.")
    output_format: Literal["markdown", "txt", "json", "html", "xml", "xmltei", "csv"] = "markdown"
    include_comments: bool = False
    include_tables: bool = True
    include_links: bool = False
    include_images: bool = False
    include_formatting: bool = True
    favor_precision: bool = Field(False, description="Less text, but surer to be the main text.")
    favor_recall: bool = Field(False, description="More text when in doubt.")
    target_language: Optional[str] = Field(None, description="Two-letter code; other languages are dropped.")

    @model_validator(mode="after")
    def check_source(self):
        if not self.url and not self.html:
            raise ValueError("send url or html")
        if self.url and not self.url.lower().startswith(("http://", "https://")):
            raise ValueError("url must start with http:// or https://")
        return self


@app.get("/health")
def health():
    return {"status": "ok", "trafilatura": trafilatura.__version__}


# Plain 'def': FastAPI runs it in a thread, so a slow page blocks nobody else.
@app.post("/extract", dependencies=[Depends(check_key)])
def extract(req: ExtractRequest):
    page = req.html or fetch(req.url)
    options = req.model_dump(exclude={"url", "html"})
    content = trafilatura.extract(page, url=req.url, **options)
    if not content:
        raise HTTPException(422, "No main text found in the page.")
    meta = trafilatura.extract_metadata(page, default_url=req.url)
    fields = ("title", "author", "date", "sitename", "description", "url")
    return {
        "url": req.url,
        "format": req.output_format,
        "metadata": {name: getattr(meta, name, None) for name in fields},
        "content": content,
    }


if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=PORT)
PYTHON
  chmod 0644 "$TF_API"
}

tf_write_unit() {
  cat >"$TF_UNIT" <<UNIT
# Written by proxmox-recipes. Every update writes this file again: change
# settings in ${DS_ENV}, or use 'systemctl edit trafilatura-api'.
[Unit]
Description=Trafilatura API
After=network-online.target
Wants=network-online.target

[Service]
DynamicUser=true
EnvironmentFile=${DS_ENV}
Environment=PYTHONDONTWRITEBYTECODE=1
MemoryMax=2G
ExecStart=${TF_CURRENT}/venv/bin/python ${TF_API}
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT
}
