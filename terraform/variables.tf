# =============================================================================
# variables.tf (raiz) — Variáveis de entrada da solução
# A variável aws_region está declarada em versions.tf, junto ao provider.
# =============================================================================

variable "project_name" {
  description = "Prefixo usado nos nomes e tags dos recursos."
  type        = string
  default     = "moodle"
}

# ----------------------------------------------------------------------------
# Rede — valores conforme docs/architecture.md e docs/architecture-design.md
# ----------------------------------------------------------------------------

variable "vpc_cidr" {
  description = "Bloco CIDR da VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR da subnet pública (hospeda a EC2)."
  type        = string
  default     = "10.0.1.0/24"
}

variable "public_subnet_az" {
  description = "Zona de disponibilidade da subnet pública."
  type        = string
  default     = "us-east-1a"
}

variable "public_subnet_b_cidr" {
  description = "CIDR da subnet pública B (segunda AZ, exigida pelo enunciado da prova)."
  type        = string
  default     = "10.0.4.0/24"
}

variable "public_subnet_b_az" {
  description = "Zona de disponibilidade da subnet pública B (diferente da pública A)."
  type        = string
  default     = "us-east-1b"
}

variable "private_subnet_a_cidr" {
  description = "CIDR da subnet privada A (hospeda o RDS)."
  type        = string
  default     = "10.0.2.0/24"
}

variable "private_subnet_a_az" {
  description = "Zona de disponibilidade da subnet privada A."
  type        = string
  default     = "us-east-1a"
}

variable "private_subnet_b_cidr" {
  description = "CIDR da subnet privada B (exigida pelo DB Subnet Group: 2 AZs)."
  type        = string
  default     = "10.0.3.0/24"
}

variable "private_subnet_b_az" {
  description = "Zona de disponibilidade da subnet privada B (deve ser diferente da A)."
  type        = string
  default     = "us-east-1b"
}

# ----------------------------------------------------------------------------
# Segurança
# ----------------------------------------------------------------------------

variable "ssh_allowed_cidr" {
  description = "ATENÇÃO (segurança): único endereço IPv4 autorizado a acessar a EC2 via SSH (porta 22), obrigatoriamente no formato IP/32 (ex.: 203.0.113.10/32). Sem valor padrão: informe em terraform.tfvars ou TF_VAR_ssh_allowed_cidr."
  type        = string

  # Aceita somente IPv4 válido com prefixo /32 (um único host).
  # Rejeita IPv6, CIDRs inválidos, faixas mais amplas (/0 a /31) e 0.0.0.0/32.
  validation {
    condition = (
      can(regex("^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/32$", var.ssh_allowed_cidr))
      && var.ssh_allowed_cidr != "0.0.0.0/32"
    )
    error_message = "ssh_allowed_cidr deve ser um único endereço IPv4 no formato IP/32 (ex.: 203.0.113.10/32). IPv6, CIDRs inválidos e faixas mais amplas não são permitidos."
  }
}

# ----------------------------------------------------------------------------
# Banco de dados (módulo database)
# ----------------------------------------------------------------------------

variable "db_name" {
  description = "Nome do banco de dados inicial do Moodle."
  type        = string
  default     = "moodle"
}

variable "db_username" {
  description = "Usuário master do RDS (sensível). Sem valor padrão: informe em terraform.tfvars ou TF_VAR_db_username."
  type        = string
  sensitive   = true
}

variable "db_password" {
  description = "Senha master do RDS (sensível e efêmera: não vai para o state nem para o plano). Sem valor padrão: informe via TF_VAR_db_password."
  type        = string
  sensitive   = true
  ephemeral   = true
}

variable "db_password_version" {
  description = "Incremente para aplicar uma nova senha (argumentos write-only não são comparados pelo Terraform)."
  type        = number
  default     = 1
}

variable "backup_retention_period" {
  description = "Dias de retenção dos backups automáticos do RDS."
  type        = number
  default     = 1
}

variable "skip_final_snapshot" {
  description = "Se true, o destroy não cria snapshot final (ambiente acadêmico)."
  type        = bool
  default     = true
}

variable "deletion_protection" {
  description = "Proteção contra exclusão do RDS (false no Learner Lab para permitir o destroy)."
  type        = bool
  default     = false
}

# ----------------------------------------------------------------------------
# Computação (módulo compute)
# ----------------------------------------------------------------------------

variable "instance_profile_name" {
  description = "Instance profile pré-existente do Learner Lab (LabInstanceProfile, associado à role LabRole), consultado via data source."
  type        = string
  default     = "LabInstanceProfile"
}

variable "existing_key_name" {
  description = "Key pair já existente (ex.: vockey). Use esta opção OU ec2_public_key."
  type        = string
  default     = null
}

variable "ec2_public_key" {
  description = "Chave pública OpenSSH para criar um key pair. Use esta opção OU existing_key_name."
  type        = string
  default     = null
  sensitive   = true
}

variable "docker_compose_version" {
  description = "Versão do plugin Docker Compose v2 instalada na EC2."
  type        = string
  default     = "v2.29.7"
}

variable "moodle_admin_user" {
  description = "Usuário administrador do Moodle."
  type        = string
  default     = "admin"
}

variable "moodle_admin_email" {
  description = "E-mail do administrador do Moodle."
  type        = string
  default     = "admin@example.com"
}

variable "moodle_site_fullname" {
  description = "Nome completo do site Moodle."
  type        = string
  default     = "Moodle DevOps UNIFAAT"
}

variable "moodle_site_shortname" {
  description = "Nome curto do site Moodle."
  type        = string
  default     = "moodle"
}

variable "moodle_admin_password" {
  description = "Senha do administrador do Moodle (sensível e efêmera). Sem valor padrão: informe via TF_VAR_moodle_admin_password."
  type        = string
  sensitive   = true
  ephemeral   = true
}

variable "moodle_admin_password_version" {
  description = "Incremente para gravar uma nova senha do administrador no SSM."
  type        = number
  default     = 1
}

# TODO: (melhoria futura, produção) migrar as credenciais para o AWS Secrets
#       Manager com rotação automática (ver Escalabilidade), em conta sem as
#       restrições do Learner Lab.
