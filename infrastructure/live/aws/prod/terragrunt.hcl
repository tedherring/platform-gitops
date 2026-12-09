include "root" {
  path = find_in_parent_folders()
}

terraform {
  source = "${get_parent_terragrunt_dir()}/modules//eks-cluster"
}

locals {
  cloud       = "aws"
  region      = "us-east-1"
  environment = "prod"
}

inputs = {
  environment         = local.environment
  kubernetes_version  = "1.30"
  node_instance_types = ["m6i.large"]
  node_min_size       = 3
  node_max_size       = 6
  node_desired_size   = 3
}
