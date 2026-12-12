#!/bin/sh
# Creates (or upgrades) the relational-jdbc schema and bootstraps the realms with the root principal.
# Idempotent: runs before every server start. Polaris >= 1.8 no longer creates its schema itself.
set -eu

SQL_DIR=/opt/polaris/sql/postgres
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

latest=$(ls "$SQL_DIR" 2>/dev/null | sed -n 's/^schema-v\([0-9][0-9]*\)\.sql$/\1/p' | sort -n | tail -1)
if [ -z "$latest" ]; then
  echo "schema: no schema-vN.sql under $SQL_DIR" >&2
  exit 1
fi
driver=$(ls /deployments/lib/main/org.postgresql.postgresql-*.jar | head -1)

# Upstream ships only full schema-vN.sql files (CREATE ... IF NOT EXISTS + version upsert) and no
# migrations: databases created by older releases get the documented deltas first.
#   v4 -> v5: idempotency_records dropped, events.catalog_id nullable
#   v5 -> v6: idx_locations recreated (leads with catalog_id)
cat > "$work/schema.sql" <<'EOF'
CREATE SCHEMA IF NOT EXISTS polaris_schema;
SET search_path TO polaris_schema;
DO $$ DECLARE current_version INT; BEGIN
  IF to_regclass('polaris_schema.version') IS NOT NULL THEN
    SELECT version_value INTO current_version FROM polaris_schema.version WHERE version_key = 'version';
    IF current_version IS NOT NULL AND current_version < 5 THEN
      DROP TABLE IF EXISTS polaris_schema.idempotency_records;
      ALTER TABLE polaris_schema.events ALTER COLUMN catalog_id DROP NOT NULL;
    END IF;
    IF current_version IS NOT NULL AND current_version < 6 THEN
      DROP INDEX IF EXISTS polaris_schema.idx_locations;
    END IF;
  END IF;
END $$;
EOF
cat "$SQL_DIR/schema-v$latest.sql" >> "$work/schema.sql"
echo "schema: applying schema-v$latest.sql"
# A database created with the release (CloudNativePG) accepts connections a minute or two after the pod starts.
attempt=1
until java -cp "$driver" /etc/polaris/chart/PolarisJdbcSqlRunner.java "$work/schema.sql"; do
  if [ "$attempt" -ge "${DB_WAIT_ATTEMPTS:-30}" ]; then
    echo "schema: the database still refuses after $attempt attempts" >&2
    exit 1
  fi
  echo "schema: attempt $attempt failed, retrying in 10s"
  attempt=$((attempt + 1))
  sleep 10
done

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

# {"REALM": {"client-id": "...", "client-secret": "..."}, ...}
id=$(json_escape "$(cat /etc/polaris/root/client-id)")
secret=$(json_escape "$(cat /etc/polaris/root/client-secret)")
{
  printf '{'
  sep=''
  for realm in $(printf '%s' "$POLARIS_REALMS" | tr ',' ' '); do
    printf '%s"%s": {"client-id": "%s", "client-secret": "%s"}' "$sep" "$(json_escape "$realm")" "$id" "$secret"
    sep=', '
  done
  printf '}\n'
} > "$work/credentials.json"

echo "bootstrap: realms $POLARIS_REALMS"
if polaris-admin bootstrap --credentials-file "$work/credentials.json" > "$work/bootstrap.log" 2>&1; then
  grep -v -i secret "$work/bootstrap.log" || true
elif grep -q -i -e 'already been bootstrapped' -e 'please first purge the metastore' "$work/bootstrap.log"; then
  echo "bootstrap: already done"
else
  grep -v -i secret "$work/bootstrap.log" >&2 || true
  exit 1
fi
