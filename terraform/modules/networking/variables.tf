# =============================================================================
# modules/networking/variables.tf — Entradas do módulo de rede
# =============================================================================

variable "project_name" {
  description = "Prefixo usado nos nomes (tag Name) dos recursos."
  type        = string
}

variable "vpc_cidr" {
  description = "Bloco CIDR da VPC."
  type        = string

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr deve ser um bloco CIDR IPv4 válido."
  }
}

variable "public_subnet_cidr" {
  description = "CIDR da subnet pública."
  type        = string
}

variable "public_subnet_az" {
  description = "Zona de disponibilidade da subnet pública."
  type        = string
}

variable "public_subnet_b_cidr" {
  description = "CIDR da subnet pública B."
  type        = string
}

variable "public_subnet_b_az" {
  description = "Zona de disponibilidade da subnet pública B (deve ser diferente da subnet pública A)."
  type        = string
}

variable "private_subnet_a_cidr" {
  description = "CIDR da subnet privada A."
  type        = string
}

variable "private_subnet_a_az" {
  description = "Zona de disponibilidade da subnet privada A."
  type        = string
}

variable "private_subnet_b_cidr" {
  description = "CIDR da subnet privada B."
  type        = string
}

variable "private_subnet_b_az" {
  description = "Zona de disponibilidade da subnet privada B (diferente da A)."
  type        = string
}

variable "ssh_allowed_cidr" {
  description = "ATENÇÃO (segurança): único endereço IPv4 autorizado para SSH (porta 22), no formato IP/32."
  type        = string

  # Defesa em profundidade: mesma regra da raiz, caso o módulo seja reutilizado.
  validation {
    condition = (
      can(regex("^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/32$", var.ssh_allowed_cidr))
      && var.ssh_allowed_cidr != "0.0.0.0/32"
    )
    error_message = "ssh_allowed_cidr deve ser um único endereço IPv4 no formato IP/32. IPv6, CIDRs inválidos e faixas mais amplas não são permitidos."
  }
}

# TODO: (melhoria futura, fora do escopo do Learner Lab) substituir o acesso
#       SSH pelo AWS Systems Manager Session Manager e remover a porta 22.
