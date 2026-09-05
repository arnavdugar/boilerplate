#!/bin/sh

set -eu

# Check checksums before replaying the SQL in Atlas's disposable dev database.
atlas migrate validate --dir file://migrations
db_diff=$(atlas schema diff --env app \
    --from file://migrations --to file://api/schema.sql --format '{{ sql . }}')
if [ -n "$db_diff" ]; then
    printf '%s\n' "$db_diff" >&2
    echo "Migrations do not match api/schema.sql. Generate and review a migration." >&2
    exit 1
fi
echo "Migration history matches api/schema.sql."

db_container=$(docker run --rm --detach --publish 127.0.0.1::5432 \
    --env POSTGRES_DB=app --env POSTGRES_USER=app --env POSTGRES_PASSWORD=app \
    postgres:18-alpine)
trap 'docker rm --force "$db_container" >/dev/null' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

db_attempt=0
until docker exec "$db_container" pg_isready -h 127.0.0.1 -U app -d app >/dev/null 2>&1; do
    db_attempt=$((db_attempt + 1))
    if [ "$db_attempt" -ge 60 ]; then
        echo "Test Postgres did not become ready." >&2
        exit 1
    fi
    sleep 1
done

db_address=$(docker port "$db_container" 5432/tcp)
docker exec "$db_container" psql -U app -d app -v ON_ERROR_STOP=1 \
    -c "CREATE ROLE avnadmin LOGIN CREATEDB CREATEROLE PASSWORD 'avnadmin'" \
    -c 'ALTER DATABASE app OWNER TO avnadmin' \
    -c 'ALTER SCHEMA public OWNER TO avnadmin'
docker exec "$db_container" psql -U avnadmin -d app -v ON_ERROR_STOP=1 \
    -c "CREATE ROLE api LOGIN PASSWORD 'api'" \
    -c "CREATE ROLE atlas LOGIN PASSWORD 'atlas'"
docker exec -i "$db_container" psql -U avnadmin -d app -v ON_ERROR_STOP=1 \
    --single-transaction < infra/database-grants.sql
export DATABASE_URL="postgres://atlas:atlas@$db_address/app?sslmode=disable"
export TEST_DATABASE_URL="postgres://api:api@$db_address/app?sslmode=disable"
atlas migrate apply --env app

expect_denied() {
    db_role=$1
    db_sql=$2
    if db_error=$(docker exec "$db_container" psql -U "$db_role" -d app \
        -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate -c "$db_sql" 2>&1); then
        printf 'Expected permission denial for %s: %s\n' "$db_role" "$db_sql" >&2
        exit 1
    fi
    case "$db_error" in
        *42501*) ;;
        *)
            printf 'Unexpected failure for %s: %s\n%s\n' "$db_role" "$db_sql" "$db_error" >&2
            exit 1
            ;;
    esac
}

expect_value() {
    db_sql=$1
    db_expected=$2
    db_actual=$(docker exec "$db_container" psql -U api -d app \
        -v ON_ERROR_STOP=1 -qAt -c "$db_sql")
    if [ "$db_actual" != "$db_expected" ]; then
        printf 'Expected %s, got %s: %s\n' "$db_expected" "$db_actual" "$db_sql" >&2
        exit 1
    fi
}

# Existing migrations and their revision records belong to atlas.
expect_value "SELECT tableowner FROM pg_tables
    WHERE schemaname = 'public' AND tablename = 'users'" atlas
expect_value "SELECT tableowner FROM pg_tables
    WHERE schemaname = 'atlas_schema_revisions' AND tablename = 'atlas_schema_revisions'" atlas
expect_value 'SELECT count(*) FROM public.users' 0

expect_denied api 'CREATE TABLE public.permission_denied (id integer)'
expect_denied api 'ALTER TABLE public.users ADD COLUMN permission_denied integer'
expect_denied api 'DROP TABLE public.users'
expect_denied api 'TRUNCATE public.users'
expect_denied api 'CREATE TEMPORARY TABLE permission_denied (id integer)'
expect_denied api 'SELECT * FROM atlas_schema_revisions.atlas_schema_revisions'
expect_denied api 'SET ROLE atlas'

for db_role in api atlas; do
    expect_denied "$db_role" 'CREATE DATABASE permission_denied'
    expect_denied "$db_role" 'CREATE ROLE permission_denied'
    expect_denied "$db_role" 'CREATE SCHEMA permission_denied'
    expect_denied "$db_role" 'SET ROLE app'
done

# Default grants cover future tables without another grant pass.
docker exec "$db_container" psql -U atlas -d app -v ON_ERROR_STOP=1 \
    -c 'CREATE TABLE public.permission_test (
        id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
        value text
    )' \
    -c 'ALTER TABLE public.permission_test ADD COLUMN extra text' \
    -c 'SELECT count(*) FROM atlas_schema_revisions.atlas_schema_revisions'
expect_value "INSERT INTO public.permission_test (value) VALUES ('before')
    RETURNING id IS NOT NULL" t
expect_value "UPDATE public.permission_test SET value = 'after'
    WHERE value = 'before' RETURNING value" after
expect_value 'SELECT value FROM public.permission_test' after
expect_value 'DELETE FROM public.permission_test RETURNING value' after

docker exec "$db_container" psql -U atlas -d app -v ON_ERROR_STOP=1 \
    -c 'DROP TABLE public.permission_test'
echo "Database role permissions match API and migration responsibilities."

docker exec -i "$db_container" psql -U app -d app -v ON_ERROR_STOP=1 < api/seed.sql
(cd api && go test -tags=integration -count=1 "$@" ./...)
