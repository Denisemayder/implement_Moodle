# =============================================================================
# modules/compute/outputs.tf — Saídas do módulo de computação
# =============================================================================

# Nomes exigidos pelo enunciado da prova (public_ip e public_dns).
output "public_ip" {
  description = "IP público da EC2."
  value       = aws_instance.this.public_ip
}

output "public_dns" {
  description = "DNS público da EC2."
  value       = aws_instance.this.public_dns
}

output "ec2_public_dns" {
  description = "DNS público da EC2 (acesso ao Moodle por HTTP na porta 80)."
  value       = aws_instance.this.public_dns
}

output "ec2_instance_id" {
  description = "ID da instância EC2."
  value       = aws_instance.this.id
}

output "ec2_public_ip" {
  description = "IP público da EC2."
  value       = aws_instance.this.public_ip
}

output "moodle_url" {
  description = "URL do Moodle."
  value       = "http://${aws_instance.this.public_dns}"
}

output "moodle_admin_password_ssm_parameter_name" {
  description = "Nome do parâmetro SSM com a senha do administrador (o valor não é exposto)."
  value       = aws_ssm_parameter.moodle_admin_password.name
}

# TODO: (melhoria futura) expor o Elastic IP quando ele for associado à EC2,
#       mantendo o wwwroot estável após parar e iniciar a instância.
