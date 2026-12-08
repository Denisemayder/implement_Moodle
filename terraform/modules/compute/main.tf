# =============================================================================
# modules/compute/main.tf — EC2 t3.medium (Amazon Linux 2023) com Moodle em Docker
# =============================================================================

# -----------------------------------------------------------------------------
# AMI Amazon Linux 2023 (x86_64) mais recente publicada pela Amazon.
# O filtro "al2023-ami-2023.*" exclui a variante minimal (sem AWS CLI).
# -----------------------------------------------------------------------------
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# -----------------------------------------------------------------------------
# LabRole: instance profile pré-existente do Learner Lab (somente leitura).
# Nenhum recurso aws_iam_* é criado.
# -----------------------------------------------------------------------------
data "aws_iam_instance_profile" "lab_role" {
  name = var.instance_profile_name
}

# -----------------------------------------------------------------------------
# Senha do administrador do Moodle no SSM (SecureString), mesmo padrão da E4:
# value_wo (write-only) não grava a senha no state nem no plano.
# -----------------------------------------------------------------------------
resource "aws_ssm_parameter" "moodle_admin_password" {
  name             = "/${var.project_name}/moodle/admin_password"
  description      = "Senha do administrador do Moodle"
  type             = "SecureString"
  value_wo         = var.moodle_admin_password
  value_wo_version = var.moodle_admin_password_version

  tags = {
    Name = "${var.project_name}-moodle-admin-password"
  }
}

# -----------------------------------------------------------------------------
# Key pair opcional: cria a partir de uma chave pública OU usa um existente.
# -----------------------------------------------------------------------------
resource "aws_key_pair" "this" {
  count = nonsensitive(var.ec2_public_key == null) ? 0 : 1

  key_name   = "${var.project_name}-key"
  public_key = var.ec2_public_key
}

locals {
  key_name = length(aws_key_pair.this) > 0 ? aws_key_pair.this[0].key_name : var.existing_key_name

  # Dockerfile do repositório embutido no user_data, compactado (gzip + base64)
  # para respeitar o limite de 16 KiB do user_data.
  user_data = templatefile("${path.module}/user_data.sh", {
    aws_region           = var.aws_region
    rds_address          = var.rds_address
    rds_port             = var.rds_port
    db_name              = var.db_name
    db_username          = var.db_username
    db_password_param    = var.db_password_ssm_parameter_name
    admin_password_param = aws_ssm_parameter.moodle_admin_password.name
    admin_user           = var.moodle_admin_user
    admin_email          = var.moodle_admin_email
    site_fullname        = var.moodle_site_fullname
    site_shortname       = var.moodle_site_shortname
    compose_version      = var.docker_compose_version
    dockerfile_b64gz     = base64gzip(file("${path.module}/../../../docker/Dockerfile"))
  })
}

# -----------------------------------------------------------------------------
# Instância EC2
# Dependências implícitas: rds_address e os nomes dos parâmetros SSM vêm de
# atributos de recursos, então a EC2 só é criada depois do RDS (disponível)
# e dos dois parâmetros SSM.
# -----------------------------------------------------------------------------
resource "aws_instance" "this" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = "t3.medium"
  subnet_id                   = var.public_subnet_id
  vpc_security_group_ids      = [var.ec2_security_group]
  associate_public_ip_address = true
  iam_instance_profile        = data.aws_iam_instance_profile.lab_role.name
  key_name                    = local.key_name

  # Créditos de CPU no modo "standard": evita cobrança extra do modo unlimited.
  credit_specification {
    cpu_credits = "standard"
  }

  # IMDSv2 obrigatório. hop_limit = 1 impede que contêineres (um salto a mais
  # pela bridge do Docker) alcancem o serviço de metadados e as credenciais.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  user_data = local.user_data
  # O user_data só roda no primeiro boot: uma mudança no script recria a instância.
  user_data_replace_on_change = true

  tags = {
    Name = "${var.project_name}-ec2"
  }

  lifecycle {
    precondition {
      # length() conta caracteres, não bytes (acentos ocupam 2 bytes em UTF-8).
      # O Base64 tem 4 caracteres por 3 bytes: <= 21844 garante <= 16383 bytes.
      condition     = length(base64encode(local.user_data)) <= 21844
      error_message = "O user_data renderizado excede 16 KiB (limite da AWS antes da codificação Base64)."
    }
    precondition {
      condition     = !(nonsensitive(var.ec2_public_key != null) && var.existing_key_name != null)
      error_message = "Informe apenas uma opção de key pair: ec2_public_key OU existing_key_name."
    }
  }
}

# TODO: (melhoria futura) associar um Elastic IP ou domínio próprio para manter
#       o wwwroot do Moodle estável quando a instância for parada e iniciada.
