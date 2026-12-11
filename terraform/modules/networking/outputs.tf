# =============================================================================
# modules/networking/outputs.tf — Saídas consumidas pelos módulos compute/database
# =============================================================================

output "vpc_id" {
  description = "ID da VPC."
  value       = aws_vpc.this.id
}

output "public_subnet_id" {
  description = "ID da subnet pública (usada pela EC2)."
  value       = aws_subnet.public.id
}

output "public_subnet_ids" {
  description = "IDs das subnets públicas A e B."
  value       = [aws_subnet.public.id, aws_subnet.public_b.id]
}

output "private_subnet_ids" {
  description = "IDs das subnets privadas A e B (usadas pelo DB Subnet Group)."
  value       = [aws_subnet.private_a.id, aws_subnet.private_b.id]
}

output "ec2_security_group_id" {
  description = "ID do Security Group da EC2."
  value       = aws_security_group.ec2.id
}

output "rds_security_group_id" {
  description = "ID do Security Group do RDS."
  value       = aws_security_group.rds.id
}

output "internet_gateway_id" {
  description = "ID do Internet Gateway."
  value       = aws_internet_gateway.this.id
}

# TODO: (melhoria futura, produção) expor os IDs dos NAT Gateways por AZ e do
#       Application Load Balancer quando forem adotados (ver Escalabilidade).
