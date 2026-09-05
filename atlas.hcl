env "app" {
  src = "file://api/schema.sql"
  url = urlqueryset(getenv("DATABASE_URL"), "search_path", "public")
  # A schema-scoped dev database leaves the empty file_kind enum behind between replays.
  dev = "docker://postgres/19-alpine/dev"

  migration {
    dir              = "file://migrations"
    revisions_schema = "atlas_schema_revisions"
  }
}
