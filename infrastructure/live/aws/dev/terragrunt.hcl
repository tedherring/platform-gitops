include "root" {
  path = find_in_parent_folders()
}

terraform {
  source = "${get_parent_terragrunt_dir()}/modules//eks-cluster"
}

locals {
  cloud       = "aws"
  region      = "us-east-1"
  environment = "dev"
}

inputs = {
  environment         = local.environment
  kubernetes_version  = "1.30"
  node_instance_types = ["t3.large"]
  node_min_size       = 2
  node_max_size       = 3
  node_desired_size   = 2
}
