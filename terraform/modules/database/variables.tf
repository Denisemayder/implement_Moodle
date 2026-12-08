# =============================================================================
# modules/database/variables.tf — Entradas do módulo de banco de dados
# =============================================================================

variable "project_name" {
  description = "Prefixo usado nos nomes dos recursos."
  type        = string
}

# ----------------------------------------------------------------------------
# Integração com o módulo networking
# ----------------------------------------------------------------------------

variable "private_subnet_ids" {
  description = "IDs das subnets privadas (em AZs distintas) que compõem o DB Subnet Group."
  type        = list(string)

  validation {
    condition     = length(var.private_subnet_ids) >= 2
    error_message = "O DB Subnet Group exige ao menos 2 subnets privadas em AZs distintas."
  }
}

variable "rds_security_group" {
  description = "ID do Security Group do RDS (porta 5432 liberada somente a partir do SG da EC2)."
  type        = string
}

variable "availability_zone" {
  description = "AZ da instância Single-AZ (a mesma da EC2, para menor latência e sem tráfego entre AZs)."
  type        = string
}

# ----------------------------------------------------------------------------
# Banco de dados e credenciais
# ----------------------------------------------------------------------------

variable "db_name" {
  description = "Nome do banco de dados inicial criado no RDS."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9_]{0,62}$", var.db_name))
    error_message = "db_name deve começar com letra e conter apenas letras, números e _ (máx. 63)."
  }
}

variable "db_username" {
  description = "Usuário master do RDS (sensível). Sem valor padrão."
  type        = string
  sensitive   = true

  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9_]{0,62}$", var.db_username)) && lower(var.db_username) != "rdsadmin"
    error_message = "db_username deve começar com letra, conter apenas letras, números e _ (máx. 63) e não pode ser 'rdsadmin'."
  }
}

# ephemeral = true: o valor existe só durante a execução do comando e NÃO é
# gravado no plano salvo nem no state. Só pode ser usado em argumentos
# write-only (password_wo, value_wo). Requer Terraform >= 1.10/1.11.
variable "db_password" {
  description = "Senha master do RDS (sensível e efêmera). Sem valor padrão; informe via TF_VAR_db_password."
  type        = string
  sensitive   = true
  ephemeral   = true

  # Regras do RDS PostgreSQL: 8 a 128 caracteres ASCII imprimíveis, sem / " @ e espaço.
  # Exigimos no mínimo 12 caracteres como boa prática.
  validation {
    condition     = length(var.db_password) >= 12 && length(var.db_password) <= 128 && can(regex("^[!-~]+$", var.db_password)) && !can(regex("[/\"@]", var.db_password))
    error_message = "db_password deve ter de 12 a 128 caracteres ASCII imprimíveis, sem espaço, / , \" ou @."
  }
}

variable "db_password_version" {
  description = "Versão da senha. Argumentos write-only não são comparados pelo Terraform: incremente este número para aplicar uma nova senha."
  type        = number
  default     = 1
}

# ----------------------------------------------------------------------------
# Backup e proteção (valores adequados ao ambiente acadêmico)
# ----------------------------------------------------------------------------

variable "backup_retention_period" {
  description = "Dias de retenção dos backups automáticos (0 desativa; 1 permite restauração point-in-time recente)."
  type        = number
  default     = 1

  validation {
    condition     = var.backup_retention_period >= 0 && var.backup_retention_period <= 35
    error_message = "backup_retention_period deve estar entre 0 e 35 dias."
  }
}

variable "skip_final_snapshot" {
  description = "Se true, o destroy não cria snapshot final (ambiente acadêmico temporário). Em produção, use false."
  type        = bool
  default     = true
}

variable "deletion_protection" {
  description = "Proteção contra exclusão. false no Learner Lab para permitir o destroy ao fim da sessão. Em produção, use true."
  type        = bool
  default     = false
}

# TODO: (melhoria futura, produção) parametrizar multi_az e a classe da instância
#       por variável, para habilitar o RDS Multi-AZ (ver Escalabilidade).
