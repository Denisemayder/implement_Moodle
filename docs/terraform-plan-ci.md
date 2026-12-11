### Terraform Plan — ✅ sucesso

- **Commit:** `38d6a71`
- **Totais:** 23 a adicionar, 0 a alterar, 0 a destruir
- **Execução:** https://github.com/Denisemayder/implement_Moodle/actions/runs/48685903844

<details><summary>Recursos (23)</summary>

- `module.compute.aws_instance.this` — criar
- `module.compute.aws_ssm_parameter.moodle_admin_password` — criar
- `module.database.aws_db_instance.this` — criar
- `module.database.aws_db_subnet_group.this` — criar
- `module.database.aws_ssm_parameter.db_password` — criar
- `module.networking.aws_internet_gateway.this` — criar
- `module.networking.aws_route_table.private` — criar
- `module.networking.aws_route_table.public` — criar
- `module.networking.aws_route_table_association.private_a` — criar
- `module.networking.aws_route_table_association.private_b` — criar
- `module.networking.aws_route_table_association.public` — criar
- `module.networking.aws_route_table_association.public_b` — criar
- `module.networking.aws_security_group.ec2` — criar
- `module.networking.aws_security_group.rds` — criar
- `module.networking.aws_subnet.private_a` — criar
- `module.networking.aws_subnet.private_b` — criar
- `module.networking.aws_subnet.public` — criar
- `module.networking.aws_subnet.public_b` — criar
- `module.networking.aws_vpc.this` — criar
- `module.networking.aws_vpc_security_group_egress_rule.ec2_all` — criar
- `module.networking.aws_vpc_security_group_ingress_rule.ec2_http` — criar
- `module.networking.aws_vpc_security_group_ingress_rule.ec2_ssh` — criar
- `module.networking.aws_vpc_security_group_ingress_rule.rds_postgres_from_ec2` — criar

</details>
