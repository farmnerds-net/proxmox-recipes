# speaches

[speaches](https://speaches.ai/) is a speech server for your own network. It
turns speech into text with
[faster-whisper](https://github.com/SYSTRAN/faster-whisper) and text into
speech with [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) or Piper. It
has the same API as OpenAI, so apps that can use OpenAI's audio API with your
own address can use it.

## Install

Run on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/speaches.sh)"
```

The recipe follows speaches'
[Python installation](https://speaches.ai/installation/). It asks no
questions. It:

- installs [uv](https://docs.astral.sh/uv/), which also provides the Python
  version speaches needs
- downloads the newest stable release (no release candidates) and the exact
  package versions that release lists
- runs it as a service on port 8000, as its own `speaches` user
- downloads two models, about 850 MB together: `faster-whisper-small` and
  Kokoro

It uses Debian 12 because a library in the current speaches release does not
load on Debian 13.

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 12, unprivileged container |
| CPU     | 4 cores                           |
| Memory  | 6144 MB                           |
| Disk    | 20 GB                             |
| Network | DHCP on `vmbr0`                   |

It runs on the CPU only, and more cores help. On an AMD EPYC host, 12 seconds
of speech took about 7 seconds to make or to transcribe with 4 cores, and
about 4 seconds with 8.

## After install

The container's **Notes** in the Proxmox UI have a direct link to the web UI,
`http://<container-ip>:8000/`, where you can try both directions. There is no
login: anyone who can reach port 8000 can use it, so keep it on a trusted
network.

### Connecting an app

| Setting | Value |
| ------- | ----- |
| Base URL | `http://<container-ip>:8000/v1` |
| API key | anything, but not empty (most apps insist on one) |
| Speech to text model | `whisper-1` |
| Text to speech model | `tts-1` |
| Voice | `af_heart`, or another one from `/v1/audio/voices` |

From a shell:

```bash
curl http://<container-ip>:8000/v1/audio/speech \
  -H 'Content-Type: application/json' -o hello.mp3 \
  -d '{"model": "tts-1", "voice": "af_heart", "input": "Hello from Proxmox."}'

curl http://<container-ip>:8000/v1/audio/transcriptions \
  -F file=@hello.mp3 -F model=whisper-1
```

### Other models

`whisper-1` and `tts-1` are short names, set in
`/etc/speaches/model_aliases.json`. speaches itself points `whisper-1` at
`faster-whisper-large-v3`; the recipe uses `small` because large is slow on a
CPU. To switch, download the model, change the name in that file and restart:

```bash
curl -X POST http://<container-ip>:8000/v1/models/Systran/faster-whisper-large-v3
systemctl restart speaches    # inside the container
```

`http://<container-ip>:8000/v1/registry` lists every model it can download. A
model is loaded when it is first used and unloaded after 5 idle minutes, so
the first request after a break takes longer.

### Settings

Settings are in `/etc/speaches/speaches.env`
([all settings](https://speaches.ai/configuration/)). After a change, inside
the container (`pct enter <id>`):

```bash
systemctl restart speaches
```

Set `API_KEY` there to require a key for the API. The web UI stays open
without the key, so set `ENABLE_UI=false` as well.

## Ports and config

| Port | Use |
| ---- | --- |
| 8000 | Web UI, API, and API docs at `/docs` |

| Path | What |
| ---- | ---- |
| `/etc/speaches/speaches.env` | Settings |
| `/etc/speaches/model_aliases.json` | Short model names |
| `/var/lib/speaches` | Downloaded models |
| `/opt/speaches` | The program (git checkout and Python packages) |

Log: `journalctl -u speaches`. On a CPU-only container, a message about
`libonnxruntime_providers_cuda.so` (the GPU library) is normal.

## Updating

Inside the container:

```bash
recipe update
```

This upgrades the OS packages, then moves to the newest stable release and
checks that it answers. If it doesn't, the update goes back to the version
you had. speaches is offline while the new packages download. Your settings
and models are not touched. Changes made inside `/opt/speaches` are lost.

## Upstream docs

- [Documentation](https://speaches.ai/)
- [Speech to text](https://speaches.ai/usage/speech-to-text/)
- [Text to speech](https://speaches.ai/usage/text-to-speech/)
- [Open WebUI integration](https://speaches.ai/usage/open-webui-integration/)
