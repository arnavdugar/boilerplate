data "aiven_project" "app" {
  project = var.aiven_project_name
}

resource "aiven_pg" "postgres" {
  project                = var.aiven_project_name
  service_name           = var.name
  cloud_name             = var.aiven_cloud_name
  plan                   = var.aiven_postgres_plan
  termination_protection = true

  pg_user_config {
    pg_version = "18"
  }
}

resource "aiven_pg_database" "app" {
  project       = var.aiven_project_name
  service_name  = aiven_pg.postgres.service_name
  database_name = var.name
}

resource "aiven_pg_user" "api" {
  pg_allow_replication = false
  project              = var.aiven_project_name
  service_name         = aiven_pg.postgres.service_name
  username             = "api"
}

resource "aiven_pg_user" "atlas" {
  pg_allow_replication = false
  project              = var.aiven_project_name
  service_name         = aiven_pg.postgres.service_name
  username             = "atlas"
}

resource "google_secret_manager_secret" "database_ca" {
  project   = var.google_project_id
  secret_id = "${var.name}-database-ca"

  replication {
    auto {}
  }

  depends_on = [google_project_service.required]
}

resource "google_secret_manager_secret_version" "database_ca" {
  secret      = google_secret_manager_secret.database_ca.id
  secret_data = data.aiven_project.app.ca_cert

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_secret_manager_secret_iam_member" "api_database_ca" {
  project   = var.google_project_id
  secret_id = google_secret_manager_secret.database_ca.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.api.email}"
}

resource "google_secret_manager_secret" "database_api_url" {
  project   = var.google_project_id
  secret_id = "${var.name}-database-api-url"

  replication {
    auto {}
  }

  depends_on = [google_project_service.required]
}

resource "google_secret_manager_secret_version" "database_api_url" {
  secret = google_secret_manager_secret.database_api_url.id
  secret_data = format(
    "postgresql://%s:%s@%s:%d/%s?sslmode=verify-full",
    aiven_pg_user.api.username,
    urlencode(aiven_pg_user.api.password),
    aiven_pg.postgres.service_host,
    aiven_pg.postgres.service_port,
    aiven_pg_database.app.database_name,
  )

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_secret_manager_secret_iam_member" "database_api_url" {
  project   = var.google_project_id
  secret_id = google_secret_manager_secret.database_api_url.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.api.email}"
}

resource "google_secret_manager_secret" "database_atlas_url" {
  project   = var.google_project_id
  secret_id = "${var.name}-database-atlas-url"

  replication {
    auto {}
  }

  depends_on = [google_project_service.required]
}

resource "google_secret_manager_secret_version" "database_atlas_url" {
  secret = google_secret_manager_secret.database_atlas_url.id
  secret_data = format(
    "postgresql://%s:%s@%s:%d/%s?sslmode=verify-full",
    aiven_pg_user.atlas.username,
    urlencode(aiven_pg_user.atlas.password),
    aiven_pg.postgres.service_host,
    aiven_pg.postgres.service_port,
    aiven_pg_database.app.database_name,
  )

  lifecycle {
    create_before_destroy = true
  }
}

resource "terraform_data" "database_grants" {
  triggers_replace = filesha256("${path.module}/database-grants.sql")

  lifecycle {
    replace_triggered_by = [
      aiven_pg_database.app,
      aiven_pg_user.api,
      aiven_pg_user.atlas,
    ]
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -eu
      psql sslrootcert=<(printf '%s\n' "$DATABASE_CA") \
        -X --no-password --set ON_ERROR_STOP=1 --single-transaction \
        --command 'CREATE EXTENSION IF NOT EXISTS aiven_extras' \
        --command 'SELECT aiven_extras.claim_public_schema_ownership()' \
        --file database-grants.sql
    EOT
    environment = {
      DATABASE_CA       = data.aiven_project.app.ca_cert
      PGCONNECT_TIMEOUT = "15"
      PGDATABASE        = aiven_pg_database.app.database_name
      PGHOST            = aiven_pg.postgres.service_host
      PGPASSWORD        = aiven_pg.postgres.service_password
      PGPORT            = tostring(aiven_pg.postgres.service_port)
      PGSSLMODE         = "verify-full"
      PGUSER            = aiven_pg.postgres.service_username
    }
    interpreter = ["bash", "-c"]
    working_dir = path.module
  }
}
