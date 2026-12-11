# Design de Arquitetura — Moodle na AWS

> **Disciplina:** DevOps — ADS UniFAAT · **Professor:** Alexandre Tavares · **RA:** 6325028
>
> Documento elaborado a partir de [`architecture-design-template.md`](architecture-design-template.md).
>
> **Legenda de status** (usada nas tabelas abaixo):
> - **Proposto** — decisão aprovada, ainda não implementada no código Terraform.
> - **Implementado em código, aguardando validação e deploy** — presente no código Terraform, ainda sem `terraform validate`/`plan`/`apply` que comprove o funcionamento. **Nenhum recurso foi provisionado na AWS.**
> - **Implementado e validado** — presente no código e comprovado por validação registrada.
>
> **Situação desta versão:** o diagrama de arquitetura está concluído. Os módulos `networking`, `database` e `compute` estão **implementados em código, aguardando deploy**. O documento será atualizado conforme as validações avançarem, para que descreva somente o que existir de fato.
>
> **Validação pré-deploy no AWS Learner Lab (06/12/2026), sem criar recursos:**
> - Verificações de leitura: credenciais STS válidas (`assumed-role/voclabs`), região `us-east-1`, instance profile `LabInstanceProfile` (role `LabRole`), key pair `vockey`, `t3.medium` ofertada em `us-east-1a`, AMI AL2023 `ami-0f89c34c58de6af79`, PostgreSQL 15 padrão `15.17`, `db.t3.micro` disponível nas AZs usadas, `ssm:DescribeParameters` permitido, sem conflito de nomes e 1 VPC existente.
> - `terraform init`, `validate` e `plan -input=false`: sucesso, **21 recursos a criar**, 0 a alterar, 0 a destruir, nenhum recurso `aws_iam_*` e nenhum `aws_key_pair`. Os outputs `vpc_id`, `rds_endpoint` e `ec2_public_dns` estão presentes.
> - Na primeira execução `existing_key_name` não foi informado e o `key_name` da EC2 apareceu como `(known after apply)` (a instância seria criada sem key pair). O plan foi repetido com `TF_VAR_existing_key_name="vockey"`: **21 a criar, 0 a alterar, 0 a destruir, código de saída 0 e `key_name = "vockey"`**.
> - Depois dessa validação foi adicionada a subnet pública B, exigida pelo enunciado da prova (`aws_subnet` e `aws_route_table_association`). O próximo plan deve mostrar **23 recursos a criar**.

---

## Visão Geral

A solução publica o Moodle 4.1 (LMS de código aberto) na AWS. O ambiente será provisionado integralmente com Terraform, na região `us-east-1` do AWS Academy Learner Lab. A infraestrutura fica em uma VPC dedicada, dividida em camadas. Duas subnets públicas, em zonas de disponibilidade distintas, recebem tráfego da internet; a subnet pública A hospeda a instância EC2 que executa a aplicação. Duas subnets privadas, em zonas de disponibilidade distintas, compõem o DB Subnet Group do banco gerenciado Amazon RDS for PostgreSQL 15.

Na EC2 (`t3.medium`, Amazon Linux 2023), o script `user_data.sh` executa no primeiro boot e faz o seguinte:

1. Instala o Docker e o Docker Compose v2.
2. Constrói a imagem do Moodle a partir do mesmo `docker/Dockerfile` usado no ambiente local.
3. Sobe o contêiner da aplicação.
4. Executa a instalação não interativa do Moodle pelo instalador de linha de comando oficial (`admin/cli/install.php`), já apontando para o endpoint do RDS. Não depende de instalação manual pelo navegador.

O banco de dados fica isolado em subnet privada, sem IP público, e aceita conexões na porta 5432 somente a partir do Security Group da EC2. A senha do banco não é escrita no `user_data`. A proposta é armazená-la no AWS Systems Manager Parameter Store como `SecureString`, e a EC2 a lê no boot usando a LabRole. Essa opção está **condicionada à validação das permissões do Learner Lab**.

> **Ambiente local (Docker) — porta 8081 autorizada pelo professor.**
> O mapeamento de porta do ambiente local é `8081:80`, ou seja, o Moodle fica acessível em `http://localhost:8081`, e não na porta 8080 citada no enunciado. A manutenção da porta 8081 foi confirmada diretamente com o professor Alexandre Tavares em 06/12/2026, sem prejuízo na avaliação. Para validar o ambiente local, use `./scripts/health-check.sh http://localhost:8081`.
> Na AWS, o Moodle continua publicado em HTTP na **porta 80** da EC2.

As decisões de alto nível foram orientadas pelos requisitos oficiais do desafio e pelas restrições do Learner Lab: não é possível criar recursos IAM, e Route 53, ACM e CloudFront não estão disponíveis. Também pesaram a paridade com o ambiente Docker local (mesma imagem e PostgreSQL 15), o princípio do menor privilégio nas regras de rede e o menor custo compatível com os requisitos.

## Diagrama de Arquitetura

> **Status do diagrama: concluído.** O diagrama foi produzido no Draw.io com ícones oficiais da AWS e representa a arquitetura técnica **proposta**. O status de implementação de cada recurso está nas seções Decisões de Design e Componentes.
>
> - Imagem: `docs/img/arquitetura-moodle-aws.png`.
> - Fonte editável: mantida pela autora no Google Drive, para ajustes futuros caso a implementação mude.
> - O diagrama de exemplo do template (`docs/img/diagrama.png`) é mantido sem alterações e **não** representa esta solução.

![Diagrama de arquitetura — Moodle na AWS](img/arquitetura-moodle-aws.png)

Elementos representados no diagrama (cobertura exigida pela rubrica):

| Elemento | Representação |
|---|---|
| Região e VPC | `us-east-1` · VPC `10.0.0.0/16` |
| Subnets públicas | `10.0.1.0/24` · `us-east-1a` (contém a EC2) e `10.0.4.0/24` · `us-east-1b` (sem instância; exigida pelo enunciado e base para um balanceador em 2 AZs) |
| Subnets privadas | `10.0.2.0/24` · `us-east-1a` (RDS) e `10.0.3.0/24` · `us-east-1b` (sem instância; exigida pelo DB Subnet Group) |
| Internet Gateway e Route Table pública | Rota `0.0.0.0/0 → IGW` associada somente às duas subnets públicas |
| EC2 | `t3.medium` · Amazon Linux 2023 · Docker + Moodle 4.1 · porta 80 |
| RDS | PostgreSQL 15 · `db.t3.micro` · Single-AZ · `publicly_accessible = false` |
| Security Group EC2 | Entrada TCP 80 (`0.0.0.0/0`) e TCP 22 (`ssh_allowed_cidr`) |
| Security Group RDS | Entrada TCP 5432 com origem no SG da EC2 |
| Route Table privada | Somente rota `local` (`10.0.0.0/16`), sem rota para a internet |
| DB Subnet Group | Subnets privadas A e B, em 2 AZs |
| Fluxo | Internet → IGW → Route Table → EC2 (HTTP 80) → RDS (PostgreSQL 5432) |

**Componentes complementares (descritos na documentação, não desenhados no diagrama):**

| Componente | Papel na arquitetura | Status |
|---|---|---|
| LabRole (instance profile existente, via `data "aws_iam_instance_profile"`) | Fornece à EC2 credenciais temporárias para chamar APIs AWS, como a leitura do parâmetro SSM | Implementado em código, aguardando validação e deploy |
| SSM Parameter Store (`SecureString`) | Armazena a senha do banco, lida pela EC2 no boot, fora do `user_data` | Implementado em código (módulo `database`), aguardando validação e deploy — condicionado às permissões do Learner Lab |

Esses componentes não criam tráfego de rede entre as camadas representadas. Por isso foram mantidos fora do desenho, mas fazem parte da arquitetura técnica e estão detalhados nas seções Instância EC2 e Segurança.

## Decisões de Design

| Componente | Escolha | Justificativa | Status |
|---|---|---|---|
| Tipo de instância EC2 | `t3.medium` | Requisito do `CHALLENGE.md` e da rubrica de avaliação. O enunciado da prova cita `t3.micro`; foi mantida a `t3.medium` da rubrica, e a divergência está registrada aqui e no `entrega.md`. Os 4 GiB de memória e 2 vCPUs dão margem para Apache, PHP 8.1 com OPcache (256 MB configurados no Dockerfile), `memory_limit` de 256M e a construção da imagem Docker durante o boot. Isso favorece a estabilidade do ambiente | Implementado em código, aguardando validação e deploy |
| Engine do banco de dados | RDS PostgreSQL 15 | Mesma versão principal do contêiner `postgres:15` usado localmente, o que garante paridade entre os ambientes. Backups automatizados, aplicação de patches e monitoramento básico ficam a cargo do serviço gerenciado | Implementado em código, aguardando validação e deploy |
| Classe da instância RDS | `db.t3.micro` | Requisito oficial. Classe de menor porte da família t3, adequada à carga didática e econômica para o crédito do Learner Lab | Implementado em código, aguardando validação e deploy |
| AMI da EC2 | Amazon Linux 2023 via `data "aws_ami"` | AMI mantida pela AWS, com Docker disponível no repositório `dnf`. O data source busca a imagem mais recente e evita fixar um ID de AMI, que muda com o tempo e por região | Implementado em código, aguardando validação e deploy |
| Topologia de rede | 2 subnets públicas + 2 privadas, cada par em 2 AZs | Separação em camadas: a aplicação recebe tráfego da internet e o banco permanece isolado. O `aws_db_subnet_group` exige subnets privadas em pelo menos 2 AZs, e o enunciado exige pelo menos 2 subnets públicas em AZs diferentes | Implementado em código, aguardando validação e deploy |
| AZ da instância RDS | `us-east-1a`, a mesma da EC2 | Reduz a latência entre aplicação e banco e evita tráfego entre AZs | Implementado em código, aguardando validação e deploy |
| Disponibilidade do RDS | Single-AZ (`multi_az = false`) | Escopo didático. Multi-AZ adicionaria o custo de uma instância standby. **Em Single-AZ não há standby nem failover automático entre AZs** | Implementado em código, aguardando validação e deploy |
| Acesso IAM na EC2 | LabRole via `data "aws_iam_instance_profile"` | O Learner Lab não permite criar roles, policies ou instance profiles. O data source apenas lê o perfil existente. As permissões dessa role são definidas pelo ambiente e não por este projeto (ver seção Segurança) | Implementado em código, aguardando validação e deploy |
| Senha do banco | SSM Parameter Store `SecureString` | Evita expor a senha no `user_data`, que fica legível no console da EC2 e no serviço de metadados. **Condicionado à validação das permissões do Learner Lab** (`ssm:PutParameter` na criação e `ssm:GetParameter` na leitura pela EC2). Se não for permitido, nenhuma alternativa será adotada sem nova decisão | Implementado em código (criação do parâmetro), aguardando validação e deploy |
| Senha fora do state e do plano | Variável `ephemeral` + argumentos *write-only* (`password_wo`, `value_wo`) | Confirmado no schema do provider AWS 5.100.0. A senha é enviada à API, mas **não é gravada** no `terraform.tfstate` nem no plano salvo. Exige Terraform >= 1.11 (`required_version` atualizado). Como o Terraform não compara valores write-only, a troca de senha é feita incrementando `db_password_version` | Implementado em código, aguardando validação e deploy |
| Backup e exclusão do RDS | Retenção de 1 dia, `skip_final_snapshot = true`, `deletion_protection = false` | Ambiente acadêmico e temporário: 1 dia de retenção permite restauração point-in-time recente com o menor volume de backup; sem snapshot final e sem proteção contra exclusão para que o `terraform destroy` encerre o ambiente ao fim da sessão do Lab. Em produção os três valores seriam invertidos (retenção maior, snapshot final e proteção ativa). Todos são variáveis | Implementado em código, aguardando validação e deploy |
| SSL/TLS no banco | Parameter group padrão (`default.postgres15`) | No RDS for PostgreSQL 15 o parâmetro `rds.force_ssl` vem habilitado por padrão, exigindo conexões criptografadas. Ele **não** foi desabilitado. No cliente, o driver pgsql do Moodle 4.1 não tem opção de SSL; por isso o contêiner define `PGSSLMODE=verify-full` e `PGSSLROOTCERT` (bundle de CA do RDS), lidos pela libpq 17 da imagem. A compatibilidade foi comprovada no contêiner local: com `PGSSLMODE=require` a conexão sem SSL é recusada | Implementado em código, aguardando validação e deploy |
| Metadados da instância | IMDSv2 obrigatório (`http_tokens = "required"`) | Exige token de sessão para consultar o serviço de metadados, o que reduz o risco de roubo de credenciais da role via SSRF | Implementado em código, aguardando validação e deploy |
| Instalação do Moodle | `admin/cli/install.php` executado pelo `user_data.sh` | A imagem `php:8.1-apache` não lê variáveis `MOODLE_DATABASE_*`. O instalador CLI oficial permite deploy sem passo manual. A execução é condicionada à ausência de `config.php`, o que a torna idempotente | Implementado em código, aguardando validação e deploy |
| Protocolo de acesso | HTTP na porta 80 | Decisão do escopo didático. HTTPS seria possível por outros meios (por exemplo, domínio próprio com certificado de outra autoridade certificadora), mas está fora do escopo deste desafio | Implementado em código, aguardando validação e deploy |
| Docker Compose v2 | Plugin oficial `v2.29.7` baixado do GitHub com verificação SHA-256 | O Amazon Linux 2023 instala o Docker (>= 24) pelo `dnf`, mas não empacota o plugin Compose v2. A verificação do checksum garante a integridade do binário. A imagem é construída com `docker build`, sem depender do plugin buildx | Implementado em código, aguardando validação e deploy |
| Créditos de CPU da t3 | `cpu_credits = "standard"` | Instâncias t3 iniciam no modo *unlimited*, que pode gerar cobrança adicional quando o crédito de CPU se esgota. O modo *standard* evita esse custo imprevisto no Learner Lab | Implementado em código, aguardando validação e deploy |
| Saída de internet das subnets privadas | Sem NAT Gateway | O RDS não precisa iniciar conexões para a internet. Dispensar o NAT Gateway reduz custo e superfície de exposição | Implementado em código, aguardando validação e deploy |
| Estado do Terraform | Backend local, arquivo ignorado pelo Git | O backend remoto (S3 + DynamoDB) é opcional no Learner Lab. O arquivo de estado permanece fora do versionamento (`*.tfstate*` no `.gitignore`, verificado com `git check-ignore`) | Implementado e validado (o `terraform plan` usou o backend local) |

## Componentes

### VPC

| Atributo | Valor | Status |
|---|---|---|
| Recurso | `aws_vpc` | Implementado em código, aguardando validação e deploy |
| CIDR | `10.0.0.0/16` | Implementado em código, aguardando validação e deploy |
| Região | `us-east-1` | Implementado em código, aguardando validação e deploy |
| DNS | `enable_dns_support = true` e `enable_dns_hostnames = true` | Implementado em código, aguardando validação e deploy |

Papel: rede isolada que contém todos os recursos da solução. O DNS habilitado permite que a EC2 receba nome DNS público e que o endpoint do RDS seja resolvido para o IP privado dentro da VPC.

### Subnets

| Nome | Tipo | CIDR | AZ | Recurso hospedado | Status |
|---|---|---|---|---|---|
| Pública A | Pública (`map_public_ip_on_launch = true`) | `10.0.1.0/24` | `us-east-1a` | Instância EC2 | Implementado em código, aguardando validação e deploy |
| Pública B | Pública (`map_public_ip_on_launch = true`) | `10.0.4.0/24` | `us-east-1b` | Nenhum (exigida pelo enunciado; base para um ALB em 2 AZs) | Implementado em código, aguardando validação e deploy |
| Privada A | Privada | `10.0.2.0/24` | `us-east-1a` | Instância RDS | Implementado em código, aguardando validação e deploy |
| Privada B | Privada | `10.0.3.0/24` | `us-east-1b` | Nenhum (compõe o DB Subnet Group) | Implementado em código, aguardando validação e deploy |

Cada subnet `/24` tem 256 endereços, dos quais 251 são utilizáveis, pois a AWS reserva 5 endereços por subnet. As subnets privadas não têm rota para o Internet Gateway.

### Internet Gateway e Route Table

| Recurso | Configuração | Status |
|---|---|---|
| `aws_internet_gateway` | Associado à VPC | Implementado em código, aguardando validação e deploy |
| `aws_route_table` (pública) | Rota `0.0.0.0/0 → Internet Gateway`, além da rota `local` da VPC | Implementado em código, aguardando validação e deploy |
| `aws_route_table_association` (públicas) | Associa a route table pública às subnets públicas A e B | Implementado em código, aguardando validação e deploy |
| `aws_route_table` (privada) | Criada explicitamente, **sem nenhuma rota adicional**: contém apenas a rota `local` implícita da VPC (`10.0.0.0/16`). Sem rota para Internet Gateway ou NAT Gateway | Implementado em código, aguardando validação e deploy |
| `aws_route_table_association` (privadas) | Associa a route table privada às subnets privadas A (`10.0.2.0/24`) e B (`10.0.3.0/24`) | Implementado em código, aguardando validação e deploy |

A associação à route table pública, com a rota `0.0.0.0/0 → IGW`, é o que torna a subnet pública. As subnets privadas são associadas **explicitamente** a uma route table privada própria, em vez de depender da route table principal (*main*) da VPC. A route table principal é aplicada automaticamente a qualquer subnet sem associação explícita. Se alguém acrescentasse nela uma rota para a internet, as subnets privadas passariam a ter rota pública sem perceber. A associação explícita isola essa decisão.

### Security Group — EC2

| Direção | Protocolo/Porta | Origem/Destino | Finalidade | Status |
|---|---|---|---|---|
| Entrada | TCP 80 | `0.0.0.0/0` | Acesso HTTP público ao Moodle | Implementado em código, aguardando validação e deploy |
| Entrada | TCP 22 | `var.ssh_allowed_cidr` (somente um endereço IPv4 `/32`, validado) | Administração via SSH | Implementado em código, aguardando validação e deploy |
| Saída | Todos | `0.0.0.0/0` | Instalação de pacotes, download do Moodle e de imagens base, acesso ao RDS e ao SSM | Implementado em código, aguardando validação e deploy |

A variável `ssh_allowed_cidr` não tem valor padrão, traz aviso de segurança na descrição e tem uma regra de `validation`. Essa regra aceita **somente um endereço IPv4 no formato `IP/32`** e rejeita IPv6, CIDRs inválidos, `0.0.0.0/32` e qualquer faixa mais ampla (de `/0` a `/31`). As regras são declaradas como recursos separados (`aws_vpc_security_group_ingress_rule` / `aws_vpc_security_group_egress_rule`).

### Security Group — RDS

| Direção | Protocolo/Porta | Origem/Destino | Finalidade | Status |
|---|---|---|---|---|
| Entrada | TCP 5432 | Security Group da EC2 (referência entre SGs, não CIDR) | Somente a aplicação acessa o banco | Implementado em código, aguardando validação e deploy |
| Saída | Nenhuma regra | — | Security Groups são stateful: o tráfego de resposta a conexões aceitas é liberado automaticamente | Implementado em código, aguardando validação e deploy |

### Instância EC2

| Atributo | Valor | Status |
|---|---|---|
| Recurso | `aws_instance` | Implementado em código, aguardando validação e deploy |
| Tipo | `t3.medium`, créditos de CPU `standard` | Implementado em código, aguardando validação e deploy |
| AMI | Amazon Linux 2023 (x86_64), obtida via `data "aws_ami"` (filtro `al2023-ami-2023.*-x86_64`, proprietário `amazon`) | Implementado em código, aguardando validação e deploy |
| Subnet | Pública `10.0.1.0/24` (`us-east-1a`), com IP público | Implementado em código, aguardando validação e deploy |
| Volume raiz | EBS `gp3`, 20 GB, criptografado, removido junto com a instância | Implementado em código, aguardando validação e deploy |
| Key pair | `vockey`, key pair existente do Learner Lab (confirmado na conta em 06/12/2026), informado em `existing_key_name`. A alternativa `ec2_public_key` (cria `aws_key_pair`) permanece disponível; uma `precondition` impede usar as duas | Implementado em código, aguardando validação e deploy |
| Perfil IAM | Instance profile existente lido via `data "aws_iam_instance_profile"` `LabInstanceProfile`, que contém a role `LabRole` (confirmado na conta em 06/12/2026; o instance profile `LabRole` não existe) | Implementado em código, aguardando validação e deploy |
| Metadados | IMDSv2 obrigatório (`http_tokens = "required"`) e `http_put_response_hop_limit = 1` | Implementado em código, aguardando validação e deploy |
| Senha do administrador | `aws_ssm_parameter` `/<projeto>/moodle/admin_password`, `SecureString`, valor via `value_wo` | Implementado em código, aguardando validação e deploy — condicionado às permissões do Learner Lab |
| `user_data.sh` | Renderizado com `templatefile()`; 14.090 bytes medidos pelo Terraform com valores de exemplo (limite de 16.384 bytes). A `precondition` mede o tamanho em bytes pelo comprimento do Base64, porque `length()` conta caracteres; `user_data_replace_on_change = true` | Implementado em código, aguardando validação e deploy |
| Outputs | `public_ip` e `public_dns` (nomes exigidos pelo enunciado), `ec2_public_ip`, `ec2_public_dns`, `ec2_instance_id` e `moodle_url`. Na raiz ficam os outputs obrigatórios `vpc_id`, `rds_endpoint` e `ec2_public_dns`, além de `public_subnet_ids` e `private_subnet_ids` | Implementado em código, aguardando validação e deploy |
| Dependências | A EC2 recebe o endpoint do RDS, o usuário do banco (output sensível `db_username` do módulo `database`) e os nomes dos parâmetros SSM como atributos: o Terraform só a cria depois do RDS disponível e dos dois parâmetros | Implementado em código, aguardando validação e deploy |

O `user_data.sh` executa no primeiro boot (log em `/var/log/moodle-bootstrap.log`, sem `set -x` e sem imprimir senhas):
1. Instala o Docker pelo `dnf`, habilita o serviço e confirma versão >= 24.
2. Instala o plugin Docker Compose v2 com verificação do checksum SHA-256.
3. Grava o `Dockerfile` do repositório (embutido no script com gzip + base64) e baixa o bundle de CA do RDS da região.
4. Obtém o DNS público via IMDSv2 para definir o `wwwroot` do Moodle.
5. Constrói a imagem a partir do Dockerfile do projeto, preservando as extensões PHP, e gera um Compose da nuvem **sem serviço de banco** (usa o RDS), na porta 80, com volumes nomeados `moodle_html` e `moodle_data`.
6. Aguarda o RDS aceitar conexões TCP na porta 5432 (até 15 minutos).
7. **Somente se não existir o marcador de conclusão** `/var/moodledata/.moodle-install-complete` (idempotência): lê as duas senhas do SSM com a LabRole e as grava em um arquivo temporário `0600`, lido literalmente pelo `docker run --env-file`. Executa `admin/cli/install.php` de forma não interativa como `www-data`, com TLS `verify-full`. Restringe o `config.php` a `0640`, remove o arquivo temporário (inclusive em caso de erro) e só então cria o marcador. Como o `install.php` grava o `config.php` antes de criar as tabelas, um `config.php` sem marcador indica instalação interrompida: o script registra erro e termina com código 1, sem apagar nada.
8. Sobe o Moodle com `docker compose up -d` (`restart: unless-stopped`, que volta após reboot) e verifica HTTP 200 em `/login/index.php` por até 5 minutos; se não responder, termina com código 1 (falha visível no cloud-init).

### RDS PostgreSQL

| Atributo | Valor | Status |
|---|---|---|
| Recurso | `aws_db_instance` | Implementado em código, aguardando validação e deploy |
| Engine | `postgres`, versão principal 15 | Implementado em código, aguardando validação e deploy |
| Classe | `db.t3.micro` | Implementado em código, aguardando validação e deploy |
| Armazenamento | 20 GB `gp2`, criptografado em repouso | Implementado em código, aguardando validação e deploy |
| Multi-AZ | Desabilitado (Single-AZ, em `us-east-1a`) | Implementado em código, aguardando validação e deploy |
| `publicly_accessible` | `false` | Implementado em código, aguardando validação e deploy |
| Subnet group | `aws_db_subnet_group` com as subnets privadas `10.0.2.0/24` e `10.0.3.0/24` | Implementado em código, aguardando validação e deploy |
| Security Group | SG do RDS (entrada 5432 apenas do SG da EC2) | Implementado em código, aguardando validação e deploy |
| Credenciais | `username` sensível (sem padrão) e `password_wo` (write-only, versão em `password_wo_version`); nenhum valor literal | Implementado em código, aguardando validação e deploy |
| Backup | `backup_retention_period = 1` (variável), `delete_automated_backups = true`, `copy_tags_to_snapshot = true` | Implementado em código, aguardando validação e deploy |
| Snapshot final | `skip_final_snapshot = true` (variável), para ambiente didático e temporário | Implementado em código, aguardando validação e deploy |
| Proteção contra exclusão | `deletion_protection = false` (variável), para permitir o `destroy` ao fim da sessão do Lab | Implementado em código, aguardando validação e deploy |
| Parameter group | Padrão `default.postgres15`, com `rds.force_ssl` habilitado (conexões exigem SSL/TLS) | Implementado em código, aguardando validação e deploy |
| Monitoramento | `monitoring_interval = 0` e Performance Insights desligado (o monitoramento avançado exigiria uma IAM role) | Implementado em código, aguardando validação e deploy |
| Senha no SSM | `aws_ssm_parameter` `/<projeto>/db/password`, tipo `SecureString`, valor via `value_wo` | Implementado em código, aguardando validação e deploy — condicionado às permissões do Learner Lab |
| Outputs de conexão | `rds_address` (host), `rds_endpoint`, `rds_port`, `db_name`, `db_username` (sensível) e `db_password_ssm_parameter_name`. Divergência intencional em relação ao enunciado: a senha **não** é exposta como output. Ela é efêmera e write-only, portanto não existe no state; o módulo `compute` recebe apenas o nome do parâmetro SSM e a EC2 lê o valor no boot | Implementado em código, aguardando validação e deploy |

**Observação sobre disponibilidade:** o DB Subnet Group com duas AZs é exigência da API do RDS. Em uma instância Single-AZ, isso **não** cria réplica standby nem failover automático. Se a AZ `us-east-1a` falhar, a recuperação exige ação manual, por exemplo restaurar a partir de snapshot ou de backup point-in-time em uma subnet da outra AZ. As duas AZs apenas tornam possíveis essa restauração ou uma futura conversão para Multi-AZ.

## Segurança

**Isolamento de rede**
- O RDS fica em subnet privada, sem rota para o Internet Gateway, com `publicly_accessible = false`.
- O banco não é alcançável a partir da internet. *(Implementado em código, aguardando validação e deploy)*

**Security Groups com menor privilégio**
- A porta 5432 aceita apenas conexões com origem no Security Group da EC2.
- A porta 22 é restrita a `ssh_allowed_cidr`.
- Somente a porta 80 é pública. *(Implementado em código, aguardando validação e deploy)*

**Gerenciamento de credenciais**
- `db_username` (sensível) e `db_password` (sensível e **efêmera**) são variáveis **sem valor padrão**. `moodle_admin_password` segue o mesmo padrão (sensível, efêmera e sem valor padrão), com validação de complexidade compatível com a política de senha do Moodle.
- Os valores serão fornecidos por variáveis de ambiente `TF_VAR_*` ou por `terraform.tfvars`. Esse arquivo é ignorado pelo Git (`*.tfvars` no `.gitignore`).
- Nenhuma credencial é escrita em arquivos versionados; o `terraform.tfvars.example` orienta o uso de `TF_VAR_db_password` com `read -rs`. *(Implementado em código, aguardando validação e deploy)*

**Limites do `sensitive = true`**
- Esse atributo **apenas oculta** o valor na saída do `plan` e do `apply`. Ele **não criptografa** o valor.
- A presença da senha no `terraform.tfstate` e no arquivo de plano depende da implementação:
  - **Ficam gravados em texto puro** quando a senha é passada em atributos comuns, como `password` do `aws_db_instance` ou `value` do `aws_ssm_parameter`.
  - **Ficam fora do estado e do plano** com argumentos *write-only*. **Solução adotada:** `password_wo` no `aws_db_instance` e `value_wo` no `aws_ssm_parameter`, alimentados por uma variável `ephemeral`. O suporte foi confirmado no schema do provider AWS 5.100.0 e exige Terraform >= 1.11.
- **Riscos que permanecem:** o `username`, o endpoint e o ARN do parâmetro continuam no state; o valor da senha existe no RDS e no SSM (criptografado com KMS); qualquer pessoa com permissão `ssm:GetParameter` com descriptografia na conta pode lê-lo.
- Mesmo assim, o estado e os planos salvos continuam fora do Git (`*.tfstate`, `*.tfstate.*`, `tfplan`, `*.tfplan`, `*.plan`, `*.tfvars`, `*.tfvars.json` no `.gitignore`). *(Implementado em código, aguardando validação e deploy)*

**Senha fora do `user_data`**
- O conteúdo do `user_data` é legível no console da EC2 e pelo serviço de metadados.
- A senha é armazenada no SSM Parameter Store (`SecureString`), criado pelo módulo `database`; a senha do administrador fica em um segundo parâmetro `SecureString` criado pelo módulo `compute`. A EC2 lê os dois parâmetros no boot com a LabRole, somente se o Moodle ainda não estiver instalado.
- **Condicionado às permissões do Learner Lab:** a leitura (`ssm:DescribeParameters`) foi confirmada na conta; a gravação (`PutParameter`) e a leitura dos valores pela EC2 só se comprovam no deploy. Se não forem permitidas, nenhuma alternativa será implementada sem nova decisão. *(Implementado em código, aguardando validação e deploy)*

**IMDSv2 obrigatório**
- Reduz o risco de obtenção indevida das credenciais temporárias da instância. Com `http_put_response_hop_limit = 1`, os contêineres (um salto a mais pela bridge do Docker) não alcançam o serviço de metadados. *(Implementado em código, aguardando validação e deploy)*

**Uso da LabRole via data source**
- Nenhum recurso `aws_iam_*` é criado, o que atende à restrição do Learner Lab.
- **Limitação:** as permissões da LabRole são definidas pelo ambiente do Learner Lab e podem ser mais amplas que o necessário para esta aplicação. Usá-la, por si só, **não garante** o menor privilégio. *(Implementado em código, aguardando validação e deploy)*

**Criptografia em repouso**
- Armazenamento do RDS (`storage_encrypted = true`) criptografado com chave gerenciada pela AWS. *(Implementado em código, aguardando validação e deploy)*
- Volume EBS da EC2 criptografado. *(Implementado em código, aguardando validação e deploy)*

**Criptografia em trânsito (banco)**
- O RDS for PostgreSQL 15 usa `rds.force_ssl` habilitado por padrão no parameter group padrão, mantido sem alteração. *(Implementado em código, aguardando validação e deploy)*
- O Moodle conecta com `PGSSLMODE=verify-full`, que exige TLS e valida o certificado do servidor e o hostname do endpoint contra o bundle de CA oficial do RDS. *(Implementado em código, aguardando validação e deploy)*

**Riscos residuais da instalação**
- O `config.php` do Moodle guarda a senha do banco em texto puro, como exige o próprio Moodle. Mitigação: permissão `0640`, dono `www-data`, dentro de volume Docker na instância.
- Durante o `install.php`, as senhas aparecem por alguns instantes nos argumentos do processo dentro do contêiner (visíveis apenas para root na instância). Elas não aparecem no comando registrado pelo Docker, nos logs nem no `user_data`.
- O `user_data` contém o nome de usuário do banco (não a senha).
- O instance profile foi confirmado na conta: `LabInstanceProfile`, associado à role `LabRole` (o profile `LabRole`, citado na documentação de referência, não existe). A LabRole inclui a política `AmazonSSMManagedInstanceCore`, entre outras do laboratório. A leitura do SSM (`DescribeParameters`) foi confirmada; a gravação (`PutParameter`) e a leitura dos valores pela EC2 só se comprovam no deploy.

**CI/CD**
- `terraform-plan.yml` roda **automaticamente em cada Pull Request** (`pull_request`) e também **manualmente** (`workflow_dispatch`). Usa as credenciais temporárias do Learner Lab armazenadas como GitHub Secrets, incluindo `AWS_SESSION_TOKEN`. As variáveis sensíveis (`ssh_allowed_cidr`, `db_username`, `db_password`, `moodle_admin_password`) chegam como `TF_VAR_*` a partir de secrets, mascarados nos logs; `existing_key_name = vockey` não é segredo. Usa Terraform `^1.11.0` (exigido por `ephemeral` e write-only), `-input=false`, permissões mínimas (`contents: read` e `pull-requests: write`) e checkout com `persist-credentials: false`. Usa o evento `pull_request`, nunca `pull_request_target`, e só executa para PRs cuja branch de origem está no próprio repositório, de modo que código de forks não roda com os secrets. Na PR publica apenas um resumo: status, commit, totais a adicionar, alterar e destruir, endereços dos recursos e link da execução. A saída completa e os erros ficam somente no log, onde os secrets são mascarados. Se o plan falhar, o job termina com código diferente de zero. *(Implementado em código, aguardando execução no GitHub)*
- O plano não é salvo em arquivo (`-out`) nem publicado como artefato. *(Implementado em código, aguardando execução no GitHub)*
- `docker-lint.yml`: o runner cria `docker/.env` a partir do `docker/.env.example` (sem credenciais reais), pois o `.env` real não é versionado e o `docker compose config` falhava sem ele (comprovado localmente: código de saída 1). O hadolint (2.16.1, mesma imagem `latest` usada pelo CI) passa sem apontamentos: as duas ocorrências de DL3059 foram corrigidas unindo instruções `RUN` e a SC2336 (`cp -r`, comportamento dependente da implementação) foi corrigida para `cp -R`, definido pelo POSIX; a DL3008 (versões fixas no `apt-get`) é uma exceção justificada apenas na instrução de pacotes, porque o repositório Debian remove versões antigas e quebraria o build. *(Implementado e validado localmente; aguardando execução no GitHub)*
- Build de validação do Dockerfile alterado (E7, 06/12/2026): imagem construída com tag separada `moodle-dockerfile-check:e7`, sem contexto de build (nenhum arquivo da pasta `docker/` enviado ao Docker), código de saída 0 em 243 s. Comparada à imagem em uso, não houve diferença em extensões PHP, GD com JPEG, módulo `rewrite`, symlink do `moodledata`, permissões, arquivos `.ini` e versão do Moodle (4.1.22+). O número de camadas caiu de 41 para 39, pela união das instruções `RUN`. *(Implementado e validado localmente)*
- `terraform-validate.yml`: removida a condição `if: hashFiles(...)` no nível do job. A função `hashFiles()` não é permitida no `if` de jobs, e o GitHub tratava o arquivo como inválido (execução com falha e sem jobs). Os passos `init`, `fmt -check` e `validate` foram mantidos.
- `health-check.yml` foi mantido sem alteração; o health check só pode ser executado com a EC2 no ar. *(Aguardando execução no GitHub)*

**Limitações aceitas no escopo didático**
- Acesso por HTTP sem TLS: credenciais de login do Moodle trafegam sem criptografia na rede.
- Instância única exposta à internet.
- Estado do Terraform armazenado localmente.

## Escalabilidade

**Limitações atuais (escopo didático e AWS Learner Lab)**
- **EC2:** uma única instância em uma única AZ, sem balanceador de carga. É ponto único de falha. O DNS público muda se a instância for parada e iniciada, o que afeta o `wwwroot` do Moodle.
- **RDS:**
  - Instância Single-AZ `db.t3.micro`, com créditos de CPU limitados (classe burstable).
  - Sem réplicas de leitura.
  - Sem failover automático entre AZs.
- **Dados de aplicação:** o diretório `moodledata` reside no disco local da EC2, o que impede escalar horizontalmente sem armazenamento compartilhado.
- **Ambiente:** o Learner Lab tem sessões temporárias (credenciais expiram em cerca de 4 horas), orçamento limitado e restrições de permissões, inclusive de IAM.

**Evolução para um ambiente de produção**
- Application Load Balancer em subnets públicas de duas AZs, com HTTPS e certificado (ACM, em uma conta sem as restrições do Lab).
- Instâncias EC2 em subnets privadas, gerenciadas por um Auto Scaling Group a partir de um Launch Template.
- `moodledata` em Amazon EFS, compartilhado entre instâncias. Cache e sessões em Amazon ElastiCache (Redis), tornando a camada de aplicação stateless.
- RDS Multi-AZ (instância standby com failover automático) e réplicas de leitura, se necessário. Credenciais no AWS Secrets Manager com rotação.
- NAT Gateway por AZ para a saída das subnets privadas. CloudFront para conteúdo estático. Domínio próprio no Route 53.

**Mudanças necessárias no Terraform**
- Parametrizar subnets por AZ com `for_each`/`count`.
- Substituir `aws_instance` por `aws_launch_template` + `aws_autoscaling_group`.
- Adicionar `aws_lb`, `aws_lb_target_group` e `aws_lb_listener`.
- Alterar o RDS para `multi_az = true` e criar `aws_db_instance` de réplica, se aplicável.
- Adicionar `aws_efs_file_system` e `aws_efs_mount_target` por AZ.
- Adicionar `aws_nat_gateway` e as route tables privadas correspondentes.
- Migrar o estado para backend S3 com bloqueio no DynamoDB.

## Custo Estimado

> **Estimativa realizada na AWS Pricing Calculator:** [link público da estimativa](https://calculator.aws/#/estimate?id=f1971d9fe1fef2c92218b0b2d16bbef1cc050028)
> Premissas: região `us-east-1` (N. Virginia), instâncias On-Demand, uso contínuo de 730 horas/mês, valores sem impostos, sem armazenamento de backup adicional e sem transferência adicional de dados.

| Serviço | Tipo/Configuração | Custo estimado (USD/mês) |
|---|---|---|
| EC2 | `t3.medium`, Linux, On-Demand, 730h | 30,37 |
| Armazenamento EBS (EC2) | 20 GB `gp3` | 1,60 |
| RDS PostgreSQL | `db.t3.micro`, Single-AZ, 20 GB SSD (`gp2`), 730h | 15,44 |
| Endereço IPv4 público | 1 endereço associado à EC2, 730h | 3,65 |
| Backup do RDS | Retenção de backups automatizados de 1 dia (`backup_retention_period = 1`) | Não incluído (premissa: sem armazenamento de backup adicional) |
| Transferência de dados | Saída para a internet | Não incluído (premissa: sem transferência adicional) |
| SSM Parameter Store | 2 parâmetros `SecureString` (nível padrão) | Não incluído na estimativa |
| **Total estimado** | | **51,06/mês** (US$ 612,72/ano; custo inicial US$ 0,00) |

> No AWS Learner Lab o custo é debitado dos créditos do laboratório enquanto os recursos existirem. A EC2 usa créditos de CPU no modo `standard`, o que evita cobrança adicional do modo *unlimited*.
