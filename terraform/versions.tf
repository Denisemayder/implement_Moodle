# =============================================================================
# versions.tf — Versões do Terraform/provider e configuração do provider AWS
# =============================================================================

terraform {
  # >= 1.11: necessário para variáveis ephemeral (1.10) e argumentos
  # write-only como password_wo e value_wo (1.11), que mantêm a senha do
  # banco fora do state e do plano salvo.
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0" # Exigência do desafio: qualquer 5.x, nunca 6.0
    }
  }
}

# Região padrão do AWS Learner Lab (conforme docs/aws-learn-lab-setup.md).
variable "aws_region" {
  description = "Região AWS onde a infraestrutura será provisionada."
  type        = string
  default     = "us-east-1"
}

# Credenciais NÃO são declaradas aqui: o provider as obtém do ambiente
# (variáveis AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY e AWS_SESSION_TOKEN
# ou ~/.aws/credentials), como exigido pelo Learner Lab.
provider "aws" {
  region = var.aws_region

  # Tags aplicadas automaticamente a todos os recursos que as suportam.
  default_tags {
    tags = {
      Project     = var.project_name
      Environment = "learner-lab"
      ManagedBy   = "Terraform"
    }
  }
}
