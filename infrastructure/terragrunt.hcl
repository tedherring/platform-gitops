# Root Terragrunt configuration.
# Each live/<cloud>/<env>/terragrunt.hcl includes this file and supplies
# locals (cloud, region, environment) plus module inputs.

remote_state {
  backend = "local"
  config = {
    path = "${get_terragrunt_dir()}/terraform.tfstate"
  }
  generate = {
    path      = "backend.tf"
    if_exists = "overwrite_terragrunt"
  }
}

generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<EOF
%{if local.cloud == "aws"}
provider "aws" {
  region = "${local.region}"

  default_tags {
    tags = {
      Environment = "${local.environment}"
      ManagedBy   = "terragrunt"
      Repo        = "k8s-gitops"
    }
  }
}
%{endif}

%{if local.cloud == "gcp"}
provider "google" {
  project = "${local.project}"
  region  = "${local.region}"
}
%{endif}
EOF
}
