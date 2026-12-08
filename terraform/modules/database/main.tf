# =============================================================================
# modules/database/main.tf — RDS PostgreSQL 15 privado + senha no SSM
# =============================================================================

# -----------------------------------------------------------------------------
# DB Subnet Group: exige subnets em pelo menos 2 AZs (exigência da API do RDS).
# Isso NÃO cria standby nem failover automático (a instância é Single-AZ).
# -----------------------------------------------------------------------------
resource "aws_db_subnet_group" "this" {
  name        = "${var.project_name}-db-subnet-group"
  description = "Subnets privadas do RDS do Moodle (2 AZs)"
  subnet_ids  = var.private_subnet_ids

  tags = {
    Name = "${var.project_name}-db-subnet-group"
  }
}

# -----------------------------------------------------------------------------
# Instância RDS PostgreSQL 15
# -----------------------------------------------------------------------------
resource "aws_db_instance" "this" {
  identifier = "${var.project_name}-db"

  # Engine: versão principal 15; a AWS escolhe a versão menor padrão.
  # Usa o parameter group padrão (default.postgres15), que mantém
  # rds.force_ssl habilitado: as conexões precisam usar SSL/TLS.
  engine                     = "postgres"
  engine_version             = "15"
  auto_minor_version_upgrade = true
  instance_class             = "db.t3.micro"
  port                       = 5432

  # Armazenamento: 20 GB gp2 criptografado (chave KMS gerenciada pela AWS).
  # Sem max_allocated_storage: o autoscaling de armazenamento fica desligado.
  allocated_storage = 20
  storage_type      = "gp2"
  storage_encrypted = true

  # Banco e credenciais: nenhuma credencial literal no código.
  # password_wo (write-only) não é gravado no state nem no plano.
  db_name             = var.db_name
  username            = var.db_username
  password_wo         = var.db_password
  password_wo_version = var.db_password_version

  # Rede: privado, Single-AZ, na mesma AZ da EC2.
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [var.rds_security_group]
  publicly_accessible    = false
  multi_az               = false
  availability_zone      = var.availability_zone

  # Backup, snapshot final e proteção (ambiente acadêmico — ver variables.tf).
  backup_retention_period   = var.backup_retention_period
  delete_automated_backups  = true
  copy_tags_to_snapshot     = true
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${var.project_name}-db-final"
  deletion_protection       = var.deletion_protection

  # Aplica alterações sem esperar a janela de manutenção (laboratório).
  apply_immediately = true

  # Monitoramento avançado exigiria uma IAM role (bloqueado no Learner Lab).
  monitoring_interval          = 0
  performance_insights_enabled = false

  tags = {
    Name = "${var.project_name}-db"
  }
}

# -----------------------------------------------------------------------------
# Senha do banco no SSM Parameter Store (SecureString)
# A EC2 lê o parâmetro no boot usando a LabRole, sem expor a senha no
# user_data. value_wo (write-only) não grava a senha no state nem no plano.
# Condicionado à validação das permissões do Learner Lab (ssm:PutParameter).
# -----------------------------------------------------------------------------
resource "aws_ssm_parameter" "db_password" {
  name             = "/${var.project_name}/db/password"
  description      = "Senha master do RDS do Moodle"
  type             = "SecureString" # criptografado com a chave KMS aws/ssm
  value_wo         = var.db_password
  value_wo_version = var.db_password_version

  tags = {
    Name = "${var.project_name}-db-password"
  }
}

# TODO: (melhoria futura, produção) multi_az = true, deletion_protection = true,
#       skip_final_snapshot = false e retenção de backup maior que 1 dia.
