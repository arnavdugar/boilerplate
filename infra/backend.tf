terraform {
  backend "gcs" {}
}

locals {
  # Read the same settings that terraform init receives through -backend-config.
  state_backend = provider::terraform::decode_tfvars(file("${path.module}/state.gcs.tfbackend"))
}

data "google_storage_bucket" "state" {
  name = local.state_backend.bucket
}

import {
  id = local.state_backend.bucket
  to = google_storage_bucket.state
}

resource "google_storage_bucket" "state" {
  deletion_policy             = "PREVENT"
  location                    = data.google_storage_bucket.state.location
  name                        = local.state_backend.bucket
  project                     = var.google_project_id
  public_access_prevention    = "enforced"
  storage_class               = data.google_storage_bucket.state.storage_class
  uniform_bucket_level_access = true

  encryption {
    customer_managed_encryption_enforcement_config {
      restriction_mode = "NotRestricted"
    }

    customer_supplied_encryption_enforcement_config {
      restriction_mode = "FullyRestricted"
    }

    google_managed_encryption_enforcement_config {
      restriction_mode = "NotRestricted"
    }
  }

  lifecycle_rule {
    action {
      type = "Delete"
    }

    condition {
      matches_prefix     = ["${trim(local.state_backend.prefix, "/")}/"]
      matches_suffix     = [".tfstate"]
      num_newer_versions = var.state_version_retention_count
      with_state         = "ARCHIVED"
    }
  }

  versioning {
    enabled = true
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_project_iam_custom_role" "state_bucket_operator" {
  permissions = [
    "storage.buckets.get",
    "storage.buckets.getIamPolicy",
    "storage.buckets.setIamPolicy",
    "storage.buckets.update",
  ]
  project = var.google_project_id
  role_id = "${replace(var.name, "-", "_")}_state_bucket_operator"
  title   = "${var.name} state bucket operator"

  depends_on = [google_project_service.required["iam.googleapis.com"]]
}

import {
  id = "b/${local.state_backend.bucket}"
  to = google_storage_bucket_iam_policy.state
}

resource "google_storage_bucket_iam_policy" "state" {
  bucket = google_storage_bucket.state.name
  policy_data = jsonencode({
    bindings = [
      {
        members = var.state_bucket_operators
        # Build the role name from known values so the first plan shows the full policy.
        role = format(
          "projects/%s/roles/%s",
          var.google_project_id,
          google_project_iam_custom_role.state_bucket_operator.role_id,
        )
      },
      {
        members = var.state_bucket_operators
        role    = "roles/storage.objectAdmin"
      },
    ]
  })

  lifecycle {
    prevent_destroy = true
  }
}
