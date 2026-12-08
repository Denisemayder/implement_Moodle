# =============================================================================
# main.tf (raiz) — Composição dos módulos da solução Moodle na AWS
# =============================================================================

# Rede: VPC, subnets, Internet Gateway, route tables e security groups.
module "networking" {
  source = "./modules/networking"

  project_name          = var.project_name
  vpc_cidr              = var.vpc_cidr
  public_subnet_cidr    = var.public_subnet_cidr
  public_subnet_az      = var.public_subnet_az
  public_subnet_b_cidr  = var.public_subnet_b_cidr
  public_subnet_b_az    = var.public_subnet_b_az
  private_subnet_a_cidr = var.private_subnet_a_cidr
  private_subnet_a_az   = var.private_subnet_a_az
  private_subnet_b_cidr = var.private_subnet_b_cidr
  private_subnet_b_az   = var.private_subnet_b_az
  ssh_allowed_cidr      = var.ssh_allowed_cidr
}

# Banco de dados: RDS PostgreSQL 15 privado e senha no SSM Parameter Store.
module "database" {
  source = "./modules/database"

  project_name       = var.project_name
  private_subnet_ids = module.networking.private_subnet_ids
  rds_security_group = module.networking.rds_security_group_id
  availability_zone  = var.private_subnet_a_az

  db_name             = var.db_name
  db_username         = var.db_username
  db_password         = var.db_password
  db_password_version = var.db_password_version

  backup_retention_period = var.backup_retention_period
  skip_final_snapshot     = var.skip_final_snapshot
  deletion_protection     = var.deletion_protection
}

# Computação: EC2 t3.medium com Docker e Moodle, conectado ao RDS via TLS.
module "compute" {
  source = "./modules/compute"

  project_name       = var.project_name
  aws_region         = var.aws_region
  public_subnet_id   = module.networking.public_subnet_id
  ec2_security_group = module.networking.ec2_security_group_id

  rds_address                    = module.database.rds_address
  rds_port                       = module.database.rds_port
  db_name                        = module.database.db_name
  db_username                    = module.database.db_username
  db_password_ssm_parameter_name = module.database.db_password_ssm_parameter_name

  instance_profile_name  = var.instance_profile_name
  existing_key_name      = var.existing_key_name
  ec2_public_key         = var.ec2_public_key
  docker_compose_version = var.docker_compose_version

  moodle_admin_user             = var.moodle_admin_user
  moodle_admin_email            = var.moodle_admin_email
  moodle_site_fullname          = var.moodle_site_fullname
  moodle_site_shortname         = var.moodle_site_shortname
  moodle_admin_password         = var.moodle_admin_password
  moodle_admin_password_version = var.moodle_admin_password_version
}

# TODO: (melhoria futura) migrar o estado para backend remoto S3 com bloqueio
#       no DynamoDB (ver Escalabilidade); hoje o backend é local, fora do Git.
