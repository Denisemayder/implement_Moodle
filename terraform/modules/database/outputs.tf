# =============================================================================
# modules/database/outputs.tf — Saídas consumidas pela raiz e pelo módulo compute
# =============================================================================

output "rds_endpoint" {
  description = "Endpoint de conexão do RDS no formato host:porta."
  value       = aws_db_instance.this.endpoint
}

output "rds_address" {
  description = "Hostname do RDS (sem a porta), usado na configuração do Moodle."
  value       = aws_db_instance.this.address
}

output "rds_port" {
  description = "Porta do PostgreSQL no RDS."
  value       = aws_db_instance.this.port
}

output "db_name" {
  description = "Nome do banco de dados inicial."
  value       = aws_db_instance.this.db_name
}

output "db_password_ssm_parameter_name" {
  description = "Nome do parâmetro SSM (SecureString) com a senha do banco. O valor não é exposto."
  value       = aws_ssm_parameter.db_password.name
}

output "db_password_ssm_parameter_arn" {
  description = "ARN do parâmetro SSM com a senha do banco."
  value       = aws_ssm_parameter.db_password.arn
}
