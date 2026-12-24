# LiteLLM

[LiteLLM](https://docs.litellm.ai/) puts one OpenAI-style address in front of
all your AI models, local and cloud. Each app gets its own key, with its own
limits, and you see who used what.

## Install

Run this on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/litellm.sh)"
```

It asks no questions of its own. The recipe:

- installs the newest `litellm[proxy]` in a Python virtualenv
- builds the web UI from the same release's source: the Python package comes
  without it
- sets up PostgreSQL in the same container for keys and usage
- creates the master key, and turns telemetry off

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 2 cores                           |
| Memory  | 8192 MB                           |
| Disk    | 16 GB                             |
| Network | DHCP on `vmbr0`                   |

LiteLLM itself uses about 1.5 GB. The rest is for building the web UI, at
install and at every update: with 4 GB that fails.

## After install

The container's **Notes** in the Proxmox UI link to the web UI,
`http://<container-ip>:4000/ui/`. The user is `admin` and the password is the
master key. Inside the container (`pct enter <id>`):

```bash
cat /root/litellm.creds
```

There are no models yet. Add them in the web UI under **Models**, or in
`/etc/litellm/config.yaml`. For a llama.cpp server:

```yaml
model_list:
  - model_name: local
    litellm_params:
      model: openai/local
      api_base: http://192.168.1.50:8080/v1
      api_key: none
```

Then make a key for each app under **Virtual Keys** and point the app at
`http://<container-ip>:4000/v1`. Keep the master key to yourself: it can do
everything.

LiteLLM has no HTTPS of its own: keep it on a trusted network. It can email
invitations and budget alerts, but only after you
[add an SMTP server](https://docs.litellm.ai/docs/proxy/email).

## Ports and config

| Port | What |
| ---- | ---- |
| 4000/tcp | API and web UI |
| 5432/tcp | PostgreSQL, inside the container only |

Keys and passwords are in `/etc/litellm/litellm.env`, models in
`/etc/litellm/config.yaml`. After a change: `systemctl restart litellm`.
**Never change `LITELLM_SALT_KEY`**: provider keys saved in the web UI can't be
read without it.

## Updating

LiteLLM releases often. `recipe update` builds the new release next to the old
one, copies the database to `/var/backups/litellm` and switches. If the new
release does not start, the old one and its database come back.

## Upstream docs

- [Proxy quick start](https://docs.litellm.ai/docs/proxy/quick_start)
- [Virtual keys](https://docs.litellm.ai/docs/proxy/virtual_keys)
