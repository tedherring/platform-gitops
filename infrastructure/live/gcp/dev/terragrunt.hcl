include "root" {
  path = find_in_parent_folders()
}

terraform {
  source = "${get_parent_terragrunt_dir()}/modules//gke-cluster"
}

locals {
  cloud       = "gcp"
  project     = "REPLACE_WITH_GCP_PROJECT"
  region      = "us-central1"
  environment = "dev"
}

inputs = {
  environment       = local.environment
  project           = local.project
  region            = local.region
  node_machine_type = "e2-standard-2"
  node_min_size     = 1
  node_max_size     = 3
}
