# =============================================================================
# modules/compute/variables.tf — Entradas do módulo de computação
# =============================================================================

variable "project_name" {
  description = "Prefixo usado nos nomes dos recursos."
  type        = string
}

variable "aws_region" {
  description = "Região AWS (usada no user_data para o SSM e o bundle de CA do RDS)."
  type        = string
}

# ----------------------------------------------------------------------------
# Integração com networking e database
# ----------------------------------------------------------------------------

variable "public_subnet_id" {
  description = "ID da subnet pública onde a EC2 será criada."
  type        = string
}

variable "ec2_security_group" {
  description = "ID do Security Group da EC2 (HTTP 80 público e SSH 22 restrito)."
  type        = string
}

variable "rds_address" {
  description = "Hostname do RDS (sem porta). Necessário para o TLS verify-full (hostname do certificado)."
  type        = string
}

variable "rds_port" {
  description = "Porta do PostgreSQL no RDS."
  type        = number
}

variable "db_name" {
  description = "Nome do banco de dados do Moodle no RDS."
  type        = string
}

variable "db_username" {
  description = "Usuário master do RDS (sensível)."
  type        = string
  sensitive   = true
}

variable "db_password_ssm_parameter_name" {
  description = "Nome do parâmetro SSM SecureString com a senha do banco (criado pelo módulo database)."
  type        = string
}

# ----------------------------------------------------------------------------
# Instância
# ----------------------------------------------------------------------------

variable "instance_profile_name" {
  description = "Nome do instance profile pré-existente do Learner Lab (consultado via data source; nenhum IAM é criado)."
  type        = string
  default     = "LabInstanceProfile"
}

variable "existing_key_name" {
  description = "Nome de um key pair já existente na conta (ex.: vockey do Learner Lab). Use esta opção OU ec2_public_key."
  type        = string
  default     = null
}

variable "ec2_public_key" {
  description = "Chave pública OpenSSH para criar um aws_key_pair. Use esta opção OU existing_key_name."
  type        = string
  default     = null
  sensitive   = true
}

variable "docker_compose_version" {
  description = "Versão do plugin Docker Compose v2 instalada no boot (verificada por SHA-256)."
  type        = string
  default     = "v2.29.7"

  validation {
    condition     = can(regex("^v2\\.[0-9]+\\.[0-9]+$", var.docker_compose_version))
    error_message = "docker_compose_version deve ser uma versão v2 no formato v2.X.Y."
  }
}

# ----------------------------------------------------------------------------
# Moodle — valores interpolados no user_data (restritos a caracteres seguros)
# ----------------------------------------------------------------------------

variable "moodle_admin_user" {
  description = "Usuário administrador do Moodle."
  type        = string
  default     = "admin"

  validation {
    condition     = can(regex("^[a-z][a-z0-9_.-]{2,49}$", var.moodle_admin_user))
    error_message = "moodle_admin_user: 3 a 50 caracteres minúsculos (letras, números, _ . -), iniciando com letra."
  }
}

variable "moodle_admin_email" {
  description = "E-mail do administrador do Moodle."
  type        = string
  default     = "admin@example.com"

  validation {
    condition     = can(regex("^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$", var.moodle_admin_email))
    error_message = "moodle_admin_email deve ser um e-mail válido."
  }
}

variable "moodle_site_fullname" {
  description = "Nome completo do site Moodle."
  type        = string
  default     = "Moodle DevOps UNIFAAT"

  validation {
    condition     = can(regex("^[A-Za-z0-9 ._-]{3,80}$", var.moodle_site_fullname))
    error_message = "moodle_site_fullname: 3 a 80 caracteres (letras sem acento, números, espaço, . _ -)."
  }
}

variable "moodle_site_shortname" {
  description = "Nome curto do site Moodle."
  type        = string
  default     = "moodle"

  validation {
    condition     = can(regex("^[A-Za-z0-9_-]{2,30}$", var.moodle_site_shortname))
    error_message = "moodle_site_shortname: 2 a 30 caracteres (letras, números, _ -)."
  }
}

# Senha do administrador: sensível e efêmera (fora do state e do plano).
variable "moodle_admin_password" {
  description = "Senha do administrador do Moodle (sensível e efêmera). Gravada somente no SSM via value_wo."
  type        = string
  sensitive   = true
  ephemeral   = true

  # Compatível com a política de senha padrão do Moodle: maiúscula, minúscula,
  # número e símbolo; 12 a 128 caracteres ASCII imprimíveis, sem espaço.
  validation {
    condition = (
      length(var.moodle_admin_password) >= 12 && length(var.moodle_admin_password) <= 128
      && can(regex("^[!-~]+$", var.moodle_admin_password))
      && can(regex("[A-Z]", var.moodle_admin_password))
      && can(regex("[a-z]", var.moodle_admin_password))
      && can(regex("[0-9]", var.moodle_admin_password))
      && can(regex("[^A-Za-z0-9]", var.moodle_admin_password))
    )
    error_message = "moodle_admin_password: 12 a 128 caracteres ASCII sem espaço, com maiúscula, minúscula, número e símbolo."
  }
}

variable "moodle_admin_password_version" {
  description = "Versão da senha do administrador no SSM. Incremente para gravar uma nova senha."
  type        = number
  default     = 1
}

# TODO: (melhoria futura, produção) declarar as variáveis do Launch Template e
#       do Auto Scaling Group (min, max e desired) ao substituir aws_instance
#       (ver Escalabilidade).
