# A deployment runs this document with an image digest. The same document can
# later be the only thing a GitHub OIDC role is allowed to execute.
resource "aws_ssm_document" "deploy" {
  name            = "${var.name}-deploy"
  document_type   = "Command"
  document_format = "JSON"

  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Migrate the database, then roll out one TechCards image digest"
    parameters = {
      ImageDigest = {
        type           = "String"
        description    = "Digest of an image in the pilot ECR repository"
        allowedPattern = "^sha256:[0-9a-f]{64}$"
      }
      Migrate = {
        type          = "String"
        description   = "Use false only to roll back to an image compatible with the live schema"
        allowedValues = ["true", "false"]
        default       = "true"
      }
    }
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "deploy"
      inputs = {
        timeoutSeconds = "900"
        runCommand = [templatefile("${path.module}/stack/deploy.sh.tftpl", {
          region             = var.region
          name               = var.name
          repository_url     = aws_ecr_repository.api.repository_url
          log_group          = aws_cloudwatch_log_group.app.name
          compose_b64        = filebase64("${path.module}/stack/compose.yaml")
          caddyfile_b64      = filebase64("${path.module}/stack/Caddyfile")
          readiness_b64      = filebase64("${path.module}/stack/readiness.sh")
          app_secret         = aws_secretsmanager_secret.runtime["app_database_url"].name
          migration_secret   = aws_secretsmanager_secret.runtime["migration_database_url"].name
          tunnel_secret      = aws_secretsmanager_secret.runtime["tunnel_token"].name
          readiness_interval = "60"
        })]
      }
    }]
  })
}
