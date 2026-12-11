variable "vault_addr" {
  description = "Vault API address. Port-forward svc/vault to localhost:8200 first."
  type        = string
  default     = "http://localhost:8200"
}

variable "apps_kubeconfig" {
  description = "Kubeconfig for the apps cluster (used for the Vault kubernetes-auth delegation SA)."
  type        = string
  default     = "~/.kube/local-cluster-1.kubeconfig"
}

provider "vault" {
  address = var.vault_addr
  # token comes from VAULT_TOKEN env var
}

provider "kubernetes" {
  config_path = pathexpand(var.apps_kubeconfig)
}

data "local_file" "apps_kubeconfig" {
  filename = pathexpand(var.apps_kubeconfig)
}

locals {
  apps_kubeconfig = yamldecode(data.local_file.apps_kubeconfig.content)
  apps_cluster_ca = base64decode(local.apps_kubeconfig.clusters[0].cluster.certificate-authority-data)
}

# KV v2 secrets engine at secret/ — already enabled manually via UI/CLI,
# so import before first apply:
#   terraform import vault_kv_secret_backend_v2.secret secret/
resource "vault_kv_secret_backend_v2" "secret" {
  mount = "secret"
}

# Policy for apps-cluster workloads: read/write under their own namespace
resource "vault_policy" "apps-workloads" {
  name   = "apps-workloads"
  policy = <<-EOT
    path "secret/data/apps/*" {
      capabilities = ["create", "read", "update", "delete", "list"]
    }
    path "secret/metadata/apps/*" {
      capabilities = ["list", "read", "delete"]
    }
  EOT
}

# ---------------------------------------------------------------------------
# Kubernetes auth method — apps-cluster pods authenticate with their own
# ServiceAccount JWT (used by the Vault Agent Injector). No stored secret_id.
# ---------------------------------------------------------------------------

# ServiceAccount on the APPS cluster that Vault uses to call the TokenReview
# API when validating pod identity.
resource "kubernetes_service_account" "vault_auth" {
  metadata {
    name      = "vault-auth"
    namespace = "vault"
  }
}

resource "kubernetes_cluster_role_binding" "vault_auth_delegator" {
  metadata {
    name = "vault-auth-delegator"
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "system:auth-delegator"
  }
  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.vault_auth.metadata[0].name
    namespace = "vault"
  }
}

# Long-lived token for the vault-auth SA (k8s no longer auto-creates these).
resource "kubernetes_secret_v1" "vault_auth_token" {
  metadata {
    name      = "vault-auth-token"
    namespace = "vault"
    annotations = {
      "kubernetes.io/service-account.name" = kubernetes_service_account.vault_auth.metadata[0].name
    }
  }
  type                            = "kubernetes.io/service-account-token"
  wait_for_service_account_token  = true
}

resource "vault_auth_backend" "kubernetes" {
  type = "kubernetes"
}

resource "vault_kubernetes_auth_backend_config" "apps" {
  backend            = vault_auth_backend.kubernetes.path
  kubernetes_host    = "https://k3d-apps-serverlb:6443"
  kubernetes_ca_cert = local.apps_cluster_ca
  token_reviewer_jwt = kubernetes_secret_v1.vault_auth_token.data["token"]
}

# Pods in the hello-world namespace (default SA) get the apps-workloads policy.
resource "vault_kubernetes_auth_backend_role" "hello_world" {
  backend                          = vault_auth_backend.kubernetes.path
  role_name                        = "hello-world"
  bound_service_account_names      = ["default"]
  bound_service_account_namespaces = ["hello-world"]
  token_policies                   = [vault_policy.apps-workloads.name]
  token_ttl                        = 3600
}
