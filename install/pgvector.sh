# shellcheck shell=bash
#
# install/pgvector.sh - PostgreSQL with the pgvector extension.
#
# Runs inside the container, sourced by misc/install.func. Follows:
#
#   PostgreSQL:  https://www.postgresql.org/download/linux/debian/
#                (its apt repository, set up by the script that Debian's
#                postgresql-common package ships for it)
#   pgvector:    https://github.com/pgvector/pgvector#apt
#                (postgresql-18-pgvector from the same repository)
#   Extension:   https://github.com/pgvector/pgvector#upgrading
#                ('ALTER EXTENSION vector UPDATE' after a package upgrade)

PG_MAJOR=18

# shellcheck disable=SC2034  # read by misc/install.func
{
  APP_PORTS="5432/tcp"
  APP_CONFIG="/etc/postgresql/${PG_MAJOR}/main/conf.d/recipe.conf (password in /root/pgvector.creds)"
}

PG_ETC="/etc/postgresql/${PG_MAJOR}/main"
PG_NAME="vectors"
PG_CREDS="/root/pgvector.creds"

app_install() {
  local pass mem
  step "Adding PostgreSQL's apt repository"
  apt_quiet install --no-install-recommends postgresql-common openssl
  /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
  step "Installing PostgreSQL ${PG_MAJOR} and pgvector"
  apt_quiet install --no-install-recommends "postgresql-${PG_MAJOR}" "postgresql-${PG_MAJOR}-pgvector"

  step "Writing the settings"
  mem=$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)
  cat >"${PG_ETC}/conf.d/recipe.conf" <<CONF
# Written once by proxmox-recipes.
# After a change: systemctl restart postgresql@${PG_MAJOR}-main
listen_addresses = '*'
shared_buffers = '$(( mem / 4 ))MB'
effective_cache_size = '$(( mem * 3 / 4 ))MB'
# Building a vector index is much faster when it fits in this.
maintenance_work_mem = '$(( mem / 8 ))MB'
CONF
  chmod 0644 "${PG_ETC}/conf.d/recipe.conf"
  cat >>"${PG_ETC}/pg_hba.conf" <<'CONF'

# Added by proxmox-recipes: password logins from the container's own subnet.
host    all             all             samenet                 scram-sha-256
CONF
  systemctl restart "postgresql@${PG_MAJOR}-main" ||
    fail "PostgreSQL did not start; see: journalctl -u postgresql@${PG_MAJOR}-main -n 50"

  step "Creating the ${PG_NAME} database"
  pass=$(openssl rand -hex 24)
  pg_sql postgres <<SQL
CREATE ROLE ${PG_NAME} LOGIN PASSWORD '${pass}';
CREATE DATABASE ${PG_NAME} OWNER ${PG_NAME};
SQL
  pg_sql "$PG_NAME" <<<'CREATE EXTENSION vector SCHEMA public;'
  (umask 077; printf 'Database: %s\nUser:     %s\nPassword: %s\n' "$PG_NAME" "$PG_NAME" "$pass" >"$PG_CREDS")

  step "Checking pgvector"
  [[ "$(PGPASSWORD="$pass" psql -X -q -A -t -h 127.0.0.1 -U "$PG_NAME" -d "$PG_NAME" \
    -c "SELECT '[1,2,3]'::vector <-> '[1,2,5]'::vector")" == 2 ]] ||
    fail "pgvector does not work; see: journalctl -u postgresql@${PG_MAJOR}-main -n 50"
}

# The OS upgrade that 'recipe update' runs first has updated the packages;
# each database still has to be told about a new pgvector.
app_update() {
  local db
  pg_isready -q -t 30 || fail "PostgreSQL does not answer; see: journalctl -u postgresql@${PG_MAJOR}-main -n 50"
  step "Updating the vector extension"
  while IFS= read -r db; do
    if [[ "$(pg_sql "$db" <<<"SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'vector'")" == 1 ]]; then
      pg_sql "$db" <<<'ALTER EXTENSION vector UPDATE;'
    fi
  done < <(pg_sql postgres <<<'SELECT datname FROM pg_catalog.pg_database WHERE datallowconn AND NOT datistemplate')
}

app_version() {
  pg_sql "$PG_NAME" <<<"SELECT current_setting('server_version_num')::int / 10000 || '.' || current_setting('server_version_num')::int % 10000 || ' with pgvector ' || extversion FROM pg_catalog.pg_extension WHERE extname = 'vector'"
}

# As the admin. A database's owner can put functions of their own in its search
# path, so only PostgreSQL's built-in ones are looked up here.
# PGDATABASE, unlike 'psql -d', never reads a name as connection settings.
pg_sql() {   # <database>, SQL on stdin
  ( cd / && runuser -u postgres -- env PGDATABASE="$1" PGOPTIONS='-c search_path=pg_catalog' \
      psql -X -q -A -t -v ON_ERROR_STOP=1 )
}
