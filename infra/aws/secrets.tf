# Containers only. The owner stores the values outside Terraform so they never
# reach state or plan files.
resource "aws_secretsmanager_secret" "runtime" {
  for_each = {
    app_database_url       = "SQLAlchemy URL for the DML-only API role"
    migration_database_url = "SQLAlchemy URL for the schema-owning migration role"
    tunnel_token           = "Cloudflare Tunnel connector token"
  }

  name        = "${var.name}/${each.key}"
  description = each.value
}
