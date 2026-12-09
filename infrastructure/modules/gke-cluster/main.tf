# GKE cluster module (GCP).
# Regional cluster, private nodes, Workload Identity enabled — the GCP
# equivalent of the EKS module so the same GitOps repo targets both clouds.

terraform {
  required_version = ">= 1.5"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
}

locals {
  name = "${var.environment}-gke"
}

resource "google_container_cluster" "this" {
  name     = local.name
  location = var.region

  remove_default_node_pool = true
  initial_node_count       = 1

  network    = var.network
  subnetwork = var.subnetwork

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = false
    master_ipv4_cidr_block  = var.master_cidr
  }

  workload_identity_config {
    workload_pool = "${var.project}.svc.id.goog"
  }

  release_channel {
    channel = "REGULAR"
  }

  deletion_protection = var.environment == "prod"
}

resource "google_container_node_pool" "default" {
  name     = "default"
  location = var.region
  cluster  = google_container_cluster.this.name

  autoscaling {
    min_node_count = var.node_min_size
    max_node_count = var.node_max_size
  }

  node_config {
    machine_type = var.node_machine_type
    disk_size_gb = 50
    disk_type    = "pd-balanced"
    image_type   = "COS_CONTAINERD" # Container-Optimized OS, comparable to Bottlerocket
    oauth_scopes = ["https://www.googleapis.com/auth/cloud-platform"]

    shielded_instance_config {
      enable_secure_boot = true
    }
  }
}

output "cluster_endpoint" {
  value = google_container_cluster.this.endpoint
}

output "cluster_name" {
  value = google_container_cluster.this.name
}
