variable "vault_addr" {
  description = "Vault API address. Port-forward svc/vault to localhost:8200 first."
  type        = string
  default     = "http://localhost:8200"
}

provider "vault" {
  address = var.vault_addr
  # token comes from VAULT_TOKEN env var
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

# AppRole auth method for machine-to-machine auth (workloads never use root token)
resource "vault_auth_backend" "approle" {
  type = "approle"
}

resource "vault_approle_auth_backend_role" "hello-world" {
  backend        = vault_auth_backend.approle.path
  role_name      = "hello-world"
  token_policies = [vault_policy.apps-workloads.name]
  token_ttl      = 3600
  token_max_ttl  = 86400
  secret_id_ttl  = 0 # secret_id does not expire; rotate manually
}

output "approle_role_id" {
  value     = vault_approle_auth_backend_role.hello-world.role_id
  sensitive = false
}
