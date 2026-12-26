output "instance_id" {
  description = "Target for Session Manager and the deploy document."
  value       = aws_instance.pilot.id
}

output "ecr_repository_url" {
  description = "Repository for linux/arm64 images."
  value       = aws_ecr_repository.api.repository_url
}

output "deploy_document" {
  description = "SSM document that migrates and rolls out one digest."
  value       = aws_ssm_document.deploy.name
}

output "database_endpoint" {
  description = "RDS hostname to use with sslmode=verify-full."
  value       = aws_db_instance.pilot.address
}

output "database_master_secret_arn" {
  description = "RDS-managed admin secret. Owner use only."
  value       = aws_db_instance.pilot.master_user_secret[0].secret_arn
}
