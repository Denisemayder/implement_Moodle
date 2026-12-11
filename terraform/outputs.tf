# =============================================================================
# outputs.tf (raiz) — Saídas da solução
# =============================================================================

# Output obrigatório da rubrica.
output "vpc_id" {
  description = "ID da VPC criada."
  value       = module.networking.vpc_id
}

output "public_subnet_id" {
  description = "ID da subnet pública (EC2)."
  value       = module.networking.public_subnet_id
}

output "public_subnet_ids" {
  description = "IDs das subnets públicas A e B."
  value       = module.networking.public_subnet_ids
}

output "private_subnet_ids" {
  description = "IDs das subnets privadas (DB Subnet Group do RDS)."
  value       = module.networking.private_subnet_ids
}

output "ec2_security_group_id" {
  description = "ID do Security Group da EC2."
  value       = module.networking.ec2_security_group_id
}

output "rds_security_group_id" {
  description = "ID do Security Group do RDS."
  value       = module.networking.rds_security_group_id
}

# Output obrigatório da rubrica (formato host:porta).
output "rds_endpoint" {
  description = "Endpoint do RDS PostgreSQL (host:porta)."
  value       = module.database.rds_endpoint
}

output "rds_port" {
  description = "Porta do PostgreSQL no RDS."
  value       = module.database.rds_port
}

output "db_password_ssm_parameter_name" {
  description = "Nome do parâmetro SSM com a senha do banco (o valor não é exibido)."
  value       = module.database.db_password_ssm_parameter_name
}

# Output obrigatório da rubrica.
output "ec2_public_dns" {
  description = "DNS público da EC2."
  value       = module.compute.ec2_public_dns
}

output "ec2_instance_id" {
  description = "ID da instância EC2."
  value       = module.compute.ec2_instance_id
}

output "moodle_url" {
  description = "URL do Moodle (HTTP, porta 80)."
  value       = module.compute.moodle_url
}

output "moodle_admin_password_ssm_parameter_name" {
  description = "Nome do parâmetro SSM com a senha do administrador (o valor não é exibido)."
  value       = module.compute.moodle_admin_password_ssm_parameter_name
}

# TODO: (melhoria futura, produção) expor a URL HTTPS do Application Load
#       Balancer com domínio próprio e certificado (ver Escalabilidade).
