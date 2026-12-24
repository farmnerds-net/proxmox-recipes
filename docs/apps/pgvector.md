# PostgreSQL + pgvector

[PostgreSQL](https://www.postgresql.org/) with
[pgvector](https://github.com/pgvector/pgvector), which stores embeddings and
finds the most similar ones with plain SQL. Your documents, their details and
their vectors live in one database.

## Install

Run this on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/pgvector.sh)"
```

It asks no questions of its own. The recipe:

- installs PostgreSQL 18 and pgvector from PostgreSQL's own apt repository
- creates a database and a user, both called `vectors`, with a password
- turns on the `vector` extension in it
- lets machines on the container's own subnet connect with a password

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 2 cores                           |
| Memory  | 4096 MB                           |
| Disk    | 32 GB                             |
| Network | DHCP on `vmbr0`                   |

## After install

Show the password, inside the container (`pct enter <id>`):

```bash
cat /root/pgvector.creds
```

Then connect with `postgresql://vectors:<password>@<container-ip>:5432/vectors`
and try it:

```sql
CREATE TABLE items (id bigserial PRIMARY KEY, body text, embedding vector(3));
INSERT INTO items (body, embedding) VALUES ('a', '[1,2,3]'), ('b', '[9,9,9]');
CREATE INDEX ON items USING hnsw (embedding vector_cosine_ops);
SELECT body FROM items ORDER BY embedding <=> '[1,2,4]' LIMIT 1;
```

The number in `vector(3)` must match your embedding model: 1024 for
`BAAI/bge-m3`, the default of the [TEI](tei.md) recipe.

### Another database

As the admin, inside the container. The extension is turned on per database:

```bash
runuser -u postgres -- createuser --pwprompt myapp
runuser -u postgres -- createdb --owner=myapp myapp
runuser -u postgres -- psql -d myapp -c 'CREATE EXTENSION vector'
```

## Ports and config

| Port | What |
| ---- | ---- |
| 5432/tcp | PostgreSQL |

Settings are in `/etc/postgresql/18/main/conf.d/recipe.conf`, and who may
connect is in `/etc/postgresql/18/main/pg_hba.conf` (add a line there for
clients on another subnet). After a change: `systemctl restart postgresql`.

## Updating

`recipe update` installs new PostgreSQL 18 and pgvector releases, and updates
the extension in every database that uses it. It never moves to the next major
version (19) by itself: that needs a
[migration](https://www.postgresql.org/docs/current/upgrading.html).

## Upstream docs

- [pgvector](https://github.com/pgvector/pgvector#getting-started)
- [PostgreSQL on Debian](https://www.postgresql.org/download/linux/debian/)
