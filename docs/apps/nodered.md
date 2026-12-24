# Node-RED

[Node-RED](https://nodered.org/) connects devices, web services and AI tools
by drawing flows in the browser.

## Install

Run this on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/nodered.sh)"
```

It asks no questions of its own. The recipe:

- installs Node.js 24 from NodeSource and Node-RED from npm
- runs it as its own `nodered` user (upstream's script for Debian would run
  it as root here)
- creates an editor login, `admin`, and turns usage reports off

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 2 cores                           |
| Memory  | 1024 MB                           |
| Disk    | 8 GB                              |
| Network | DHCP on `vmbr0`                   |

## After install

The container's **Notes** in the Proxmox UI link to the editor,
`http://<container-ip>:1880/`. Show its password, inside the container
(`pct enter <id>`):

```bash
cat /root/nodered.creds
```

The login protects the editor only. Pages and web hooks **your flows** serve
are open to anyone who can reach the port, unless you set `httpNodeAuth` in
the settings.

Someone who can edit flows can run any command as the `nodered` user, so treat
the login like a shell password.

Add more nodes with **Manage palette** in the editor's menu.

## Ports and config

| Port | What |
| ---- | ---- |
| 1880/tcp | Editor, and anything your flows serve |

Settings are in `/var/lib/node-red/settings.js`, next to your flows. After a
change: `systemctl restart nodered`. Keep `credentialSecret` in that file: the
passwords in your flows can't be read without it.

## Updating

`recipe update` installs the newest Node-RED and goes back to the old one if it
does not start. Nodes you added are updated in the editor, under
**Manage palette**.

## Upstream docs

- [Running on Node.js](https://nodered.org/docs/getting-started/local)
- [Securing Node-RED](https://nodered.org/docs/user-guide/runtime/securing-node-red)
