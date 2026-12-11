# =============================================================================
# modules/networking/main.tf — VPC, subnets, IGW, route tables e security groups
# =============================================================================

# -----------------------------------------------------------------------------
# VPC
# DNS habilitado: a EC2 recebe nome DNS público e o endpoint do RDS é
# resolvido para o IP privado dentro da VPC.
# -----------------------------------------------------------------------------
resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-vpc"
  }
}

# -----------------------------------------------------------------------------
# Subnets
# -----------------------------------------------------------------------------

# Subnet pública: instâncias recebem IP público automaticamente.
resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.public_subnet_cidr
  availability_zone       = var.public_subnet_az
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.project_name}-public-subnet"
    Tier = "public"
  }
}

# Subnet pública B, em outra AZ: exigência do enunciado (pelo menos 2 subnets
# públicas em AZs diferentes). Sem instância hoje; base para um ALB em 2 AZs.
resource "aws_subnet" "public_b" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.public_subnet_b_cidr
  availability_zone       = var.public_subnet_b_az
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.project_name}-public-subnet-b"
    Tier = "public"
  }

  lifecycle {
    precondition {
      condition     = var.public_subnet_b_az != var.public_subnet_az
      error_message = "As subnets públicas precisam estar em AZs distintas."
    }
  }
}

# Subnet privada A: hospeda a instância RDS.
resource "aws_subnet" "private_a" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.private_subnet_a_cidr
  availability_zone       = var.private_subnet_a_az
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-subnet-a"
    Tier = "private"
  }
}

# Subnet privada B: sem instância; existe porque o DB Subnet Group exige 2 AZs.
resource "aws_subnet" "private_b" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.private_subnet_b_cidr
  availability_zone       = var.private_subnet_b_az
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-subnet-b"
    Tier = "private"
  }

  lifecycle {
    precondition {
      condition     = var.private_subnet_b_az != var.private_subnet_a_az
      error_message = "As subnets privadas precisam estar em AZs distintas (exigência do aws_db_subnet_group)."
    }
  }
}

# -----------------------------------------------------------------------------
# Internet Gateway
# -----------------------------------------------------------------------------
resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${var.project_name}-igw"
  }
}

# -----------------------------------------------------------------------------
# Route tables
# -----------------------------------------------------------------------------

# Pública: rota padrão 0.0.0.0/0 → IGW (a rota local da VPC é implícita).
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }

  tags = {
    Name = "${var.project_name}-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "public_b" {
  subnet_id      = aws_subnet.public_b.id
  route_table_id = aws_route_table.public.id
}

# Privada: SEM bloco route → contém apenas a rota local implícita da VPC.
# Nenhuma rota para IGW ou NAT Gateway: as subnets privadas não alcançam
# a internet e não são alcançáveis a partir dela.
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${var.project_name}-private-rt"
  }
}

resource "aws_route_table_association" "private_a" {
  subnet_id      = aws_subnet.private_a.id
  route_table_id = aws_route_table.private.id
}

resource "aws_route_table_association" "private_b" {
  subnet_id      = aws_subnet.private_b.id
  route_table_id = aws_route_table.private.id
}

# -----------------------------------------------------------------------------
# Security Group — EC2
# Regras declaradas como recursos separados (padrão recomendado no provider
# AWS 5.x), o que evita conflitos entre regras inline e regras avulsas.
# -----------------------------------------------------------------------------
resource "aws_security_group" "ec2" {
  name        = "${var.project_name}-ec2-sg"
  description = "Moodle EC2: HTTP publico e SSH restrito"
  vpc_id      = aws_vpc.this.id

  tags = {
    Name = "${var.project_name}-ec2-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "ec2_http" {
  security_group_id = aws_security_group.ec2.id
  description       = "HTTP publico para o Moodle"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "ec2_ssh" {
  security_group_id = aws_security_group.ec2.id
  description       = "SSH somente a partir do CIDR autorizado"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.ssh_allowed_cidr
}

# Saída liberada: dnf, download do Moodle/imagens, acesso ao RDS e ao SSM.
resource "aws_vpc_security_group_egress_rule" "ec2_all" {
  security_group_id = aws_security_group.ec2.id
  description       = "Saida liberada"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# -----------------------------------------------------------------------------
# Security Group — RDS
# Entrada 5432 SOMENTE a partir do SG da EC2 (referência SG → SG, não CIDR).
# Sem regra de saída: o Terraform remove a regra de saída padrão da AWS ao
# criar o SG, e as respostas são liberadas porque SGs são stateful.
# -----------------------------------------------------------------------------
resource "aws_security_group" "rds" {
  name        = "${var.project_name}-rds-sg"
  description = "Moodle RDS: PostgreSQL somente a partir do SG da EC2"
  vpc_id      = aws_vpc.this.id

  tags = {
    Name = "${var.project_name}-rds-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "rds_postgres_from_ec2" {
  security_group_id            = aws_security_group.rds.id
  description                  = "PostgreSQL a partir do SG da EC2"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.ec2.id
}

# TODO: (melhoria futura, produção) mover a EC2 para subnets privadas atrás de
#       um Application Load Balancer, com NAT Gateway por AZ para a saída.
