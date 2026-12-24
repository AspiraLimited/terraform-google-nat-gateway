terraform {
  required_version = ">= 1.3"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 4.48, < 8"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = ">= 4.53, < 8" # instance_lifecycle_policy.force_update_on_repair
    }
  }
}
