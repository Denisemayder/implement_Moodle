# Design Document

## Overview

O módulo `compute` provisiona a camada de computação da solução Moodle na AWS dentro do projeto Terraform. Sua responsabilidade é criar e configurar uma instância EC2 Amazon Linux 2023 que, no primeiro boot, instala automaticamente o Moodle 4.1 via Docker e o conecta ao banco de dados RDS PostgreSQL 15 gerenciado pelo módulo `database`.

**Tecnologias centrais:**

| Tecnologia | Versão / Configuração |
|---|---|
| EC2 | `t3.medium`, Amazon Linux 2023 (`ami-0f89c34c58de6af79`) |
| Docker | ≥ 24 (instalado via `dnf` no boot) |
| Docker Compose v2 | `v2.29.7` (plugin da CLI, verificado por SHA-256) |
| Moodle | 4.1 (instalado via `admin/cli/install.php`) |
| PHP | 8.1 (imagem base `php:8.1-apache`) |
| Apache | Versão da imagem `php:8.1-apache` |
| PostgreSQL (cliente) | Extensão `pdo_pgsql`/`pgsql` conectando ao RDS externo |
| Terraform | ≥ 1.11.0 (exigido por `ephemeral` e `value_wo`) |
| Provider AWS | `~> 5.0` |

**Estado de validação atual:**

| Validação | Status |
|---|---|
| `terraform validate` | ✅ Aprovado |
| `terraform plan` com 21 recursos + credenciais AWS reais | ✅ Aprovado (AMI e `LabInstanceProfile` resolvidos; `key_name = "vockey"`) |
| `terraform plan` com 23 recursos (configuração atual, subnet pública B adicionada) | ⏳ Pendente |
| `terraform apply` e execução real na AWS | ⏳ Pendente |

> **Divergência t3.micro vs t3.medium:** O enunciado original cita `t3.micro`; o `CHALLENGE.md` e a implementação usam `t3.medium`. A decisão foi mantida porque os 4 GiB de RAM e 2 vCPUs são necessários para o build Docker no boot (compilação de extensões PHP, download do Moodle ~180 MB) e para a execução estável de Apache + PHP + OPcache. O `t3.micro` oferece apenas 1 GiB de RAM, insuficiente para esse cenário.

---

## Architecture

### Diagrama de Arquitetura

```mermaid
flowchart TD
    Internet(["🌐 Internet"])
    IGW["Internet Gateway"]
    SG_EC2["Security Group EC2\nTCP 80 (0.0.0.0/0)\nTCP 22 (ssh_allowed_cidr)"]
    EC2["EC2 t3.medium\nAmazon Linux 2023\nmoodle-aws:4.1\n10.0.1.0/24 — us-east-1a"]
    SG_RDS["Security Group RDS\nTCP 5432 ← SG EC2"]
    RDS["RDS PostgreSQL 15\ndb.t3.micro — Single-AZ\n10.0.2.0/24 — us-east-1a\npublicly_accessible=false"]
    SSM["SSM Parameter Store\n/proj/db/password\n/proj/moodle/admin_password\n(SecureString)"]
    IMDS["IMDSv2\nhttp://169.254.169.254\n(token obrigatório)"]

    Internet --> IGW --> SG_EC2 --> EC2
    EC2 -->|"TCP 5432\nPGSSLMODE=verify-full"| SG_RDS --> RDS
    EC2 -->|"ssm:GetParameter\n(LabRole)"| SSM
    EC2 -->|"PUT token / GET public-hostname\nhop_limit=1 bloqueia containers"| IMDS
```

### Posicionamento na VPC

```
VPC 10.0.0.0/16 (us-east-1)
├── Subnet pública A: 10.0.1.0/24 (us-east-1a)  ← EC2 t3.medium
├── Subnet pública B: 10.0.4.0/24 (us-east-1b)  ← sem instância (reservada)
├── Subnet privada A: 10.0.2.0/24 (us-east-1a)  ← RDS PostgreSQL 15
└── Subnet privada B: 10.0.3.0/24 (us-east-1b)  ← sem instância (DB Subnet Group)
```

A EC2 fica na subnet pública A (`10.0.1.0/24` / `us-east-1a`) com IP público automático. O RDS fica isolado nas subnets privadas, sem rota para o Internet Gateway.

### Grafo de Dependências Terraform

O `aws_instance.this` depende implicitamente dos seguintes recursos (o Terraform os provisionará antes):

```
data.aws_ami.al2023
data.aws_iam_instance_profile.lab_role
aws_ssm_parameter.moodle_admin_password       ← nome interpolado no user_data
  └── var.moodle_admin_password (ephemeral)

[módulo networking]
  aws_subnet.public                            ← var.public_subnet_id
  aws_security_group.ec2                       ← var.ec2_security_group

[módulo database]
  aws_db_instance.this                         ← var.rds_address, var.rds_port,
                                                  var.db_name, var.db_username
  aws_ssm_parameter.db_password                ← var.db_password_ssm_parameter_name
```

Recursos independentes dentro e entre módulos são provisionados em paralelo pelo Terraform.

### Fluxo de Bootstrap (user_data.sh)

O `user_data.sh` é executado pelo cloud-init **apenas no primeiro boot** da instância. Um reboot normal não o reexecuta. O log completo é gravado em `/var/log/moodle-bootstrap.log`.

```
Passo 1 — Instalação do Docker
  dnf install -y docker → systemctl enable --now docker
  Verifica versão >= 24 → se < 24: exit 1

Passo 2 — Docker Compose v2
  Download do plugin (GitHub Releases) + verificação SHA-256
  Instalação em /usr/local/lib/docker/cli-plugins/docker-compose (0755)

Passo 3 — Preparação de /opt/moodle
  Decodifica dockerfile_b64gz (base64 -d | gunzip) → /opt/moodle/Dockerfile
  Download do bundle CA do RDS → /opt/moodle/certs/rds-ca.pem

Passo 4 — DNS público via IMDSv2
  Obtém token (PUT) → consulta public-hostname (GET com token)
  Se vazio: exit 1

Passo 5 — Build da imagem Docker
  docker build -t moodle-aws:4.1 /opt/moodle

Passo 6 — Geração do docker-compose.yml
  Serviço moodle: porta 80, PGSSLMODE=verify-full, volumes externos

Passo 7 — Aguarda disponibilidade do RDS
  loop 90 × 10s, timeout 3s via /dev/tcp/$DB_HOST/$DB_PORT
  Se inacessível após 15 min: exit 1

Passo 8 — Instalação idempotente do Moodle
  Se marcador existe → pula (Moodle já instalado)
  Se config.php existe sem marcador → exit 1 (instalação anterior interrompida)
  Senão:
    Lê senhas do SSM Parameter Store (LabRole via IMDSv2)
    Grava em $INSTALL_ENV (0600) → executa install.php via --env-file
    Remove $INSTALL_ENV (trap EXIT) → ajusta permissões config.php (0640, www-data)
    Cria marcador /var/moodledata/.moodle-install-complete

Passo 9 — Sobe o Moodle
  docker compose up -d (restart: unless-stopped → disponível após reboots)

Passo 10 — Verificação HTTP
  loop 30 × 10s: curl http://localhost/login/index.php → espera 200
  Se 200: exit 0
  Senão: exit 1
```

### Decisões Arquiteturais

| Decisão | Justificativa | Status |
|---|---|---|
| `t3.medium` com `cpu_credits = "standard"` | 4 GiB de RAM necessários para build Docker + Apache + PHP + OPcache. Modo `standard` evita cobrança extra do `unlimited` no Learner Lab | Implementado em código, aguardando `apply` |
| IMDSv2 obrigatório (`http_tokens = "required"`) + `hop_limit = 1` | Exige token de sessão para acesso ao serviço de metadados, reduzindo risco de SSRF. Hop limit 1 impede contêineres Docker (via bridge = 1 salto extra) de alcançar o IMDS e as credenciais da LabRole | Implementado em código, aguardando `apply` |
| Volume EBS gp3 20 GiB criptografado, `delete_on_termination = true` | Criptografia em repouso por padrão. Remoção automática junto com a instância facilita o `terraform destroy` no Learner Lab | Implementado em código, aguardando `apply` |
| `LabInstanceProfile` via `data "aws_iam_instance_profile"` | O Learner Lab não permite criar recursos IAM. O data source apenas lê o profile pré-existente | Implementado em código, validado no `plan` com 21 recursos |
| `value_wo` para a senha do admin no SSM | Argumentos write-only (Terraform ≥ 1.11, provider AWS 5.100.0+) não são gravados no `terraform.tfstate` nem no plano | Implementado em código, validado no `plan` |
| `base64gzip` do Dockerfile embutido no `user_data` | Elimina dependência de acesso externo ao repositório durante o boot. A compressão gzip reduz o tamanho para caber no limite de 16 KiB do `user_data` | Implementado em código, validado (`terraform validate`) |
| `user_data_replace_on_change = true` | Qualquer alteração no `user_data.sh` ou no `Dockerfile` força recriação da instância no próximo `apply`, garantindo que a nova configuração seja aplicada | Implementado em código, aguardando `apply` |
| Idempotência via marcador de instalação | O `install.php` grava o `config.php` antes de criar as tabelas. Um marcador separado (`/var/moodledata/.moodle-install-complete`) distingue conclusão de falha parcial, sem risco de reinicialização acidental | Implementado em código, aguardando `apply` |
| `restart: unless-stopped` no Compose | Garante que o contêiner Moodle reinicie automaticamente após reboots da instância, sem depender de nova execução do `user_data.sh` | Implementado em código, aguardando `apply` |
| `PGSSLMODE=verify-full` com bundle CA do RDS | O RDS for PostgreSQL 15 tem `rds.force_ssl` habilitado por padrão. `verify-full` valida o certificado e o hostname do endpoint. O bundle CA é baixado de `truststore.pki.rds.amazonaws.com` durante o boot | Implementado em código, aguardando `apply` |
| Senhas lidas do SSM em runtime (nomes interpolados, não valores) | O conteúdo do `user_data` é legível no console da EC2 e via serviço de metadados. Passar apenas o nome do parâmetro SSM evita exposição das credenciais nesse vetor | Implementado em código, aguardando validação das permissões SSM no `apply` |
| `ec2_public_key` XOR `existing_key_name` (precondition) | Impede configuração ambígua na fase de plan, antes de qualquer chamada à API AWS | Implementado em código, validado (`terraform validate`) |
| Precondition de tamanho do `user_data` (≤ 16 KiB) | A AWS rejeita `user_data` acima de 16.384 bytes. A precondition detecta a violação no `plan`, não no `apply`. Medida com `length(base64encode(...)) <= 21844` para contabilizar bytes, não caracteres UTF-8 | Implementado em código; tamanho atual medido: 14.090 bytes |
| HTTP porta 80 sem HTTPS | Restrição do escopo didático: Route 53, ACM e CloudFront não estão disponíveis no Learner Lab | Implementado em código, aguardando `apply` |

---

## Components and Interfaces

### 1. Data source `data.aws_ami.al2023`

Seleciona a AMI Amazon Linux 2023 mais recente publicada pela Amazon para a região configurada.

| Atributo | Valor |
|---|---|
| `most_recent` | `true` |
| `owners` | `["amazon"]` |
| Filtro `name` | `al2023-ami-2023.*-x86_64` (exclui variante minimal) |
| Filtro `architecture` | `x86_64` |
| Filtro `virtualization-type` | `hvm` |
| AMI resolvida (us-east-1) | `ami-0f89c34c58de6af79` (confirmado no plan com 21 recursos) |

**Interface de saída:** `data.aws_ami.al2023.id` → consumido por `aws_instance.this.ami`.

---

### 2. Data source `data.aws_iam_instance_profile.lab_role`

Lê o instance profile pré-existente do Learner Lab sem criar nenhum recurso IAM.

| Atributo | Valor |
|---|---|
| `name` | `var.instance_profile_name` (default `"LabInstanceProfile"`) |
| IAM Role associada | `LabRole` (pré-configurada pelo Learner Lab) |
| Recursos IAM criados | Nenhum |

**Interface de saída:** `data.aws_iam_instance_profile.lab_role.name` → consumido por `aws_instance.this.iam_instance_profile`.

---

### 3. `aws_ssm_parameter.moodle_admin_password`

Armazena a senha do administrador do Moodle no SSM Parameter Store como `SecureString`, de forma que o valor não apareça no `terraform.tfstate` nem no plano.

| Atributo | Valor |
|---|---|
| `name` | `/${var.project_name}/moodle/admin_password` |
| `type` | `SecureString` (criptografado com chave KMS `aws/ssm`) |
| `value_wo` | `var.moodle_admin_password` (write-only) |
| `value_wo_version` | `var.moodle_admin_password_version` |
| Terraform mínimo | ≥ 1.11.0 |

**Interface de saída:** `aws_ssm_parameter.moodle_admin_password.name` → interpolado no `user_data.sh` como `ADMIN_PASSWORD_PARAM`; exposto pelo output `moodle_admin_password_ssm_parameter_name`.

---

### 4. `aws_key_pair.this` (count condicional)

Cria um key pair a partir de uma chave pública fornecida, ou reutiliza um key pair existente (ex.: `vockey` do Learner Lab).

| Condição | Comportamento |
|---|---|
| `var.ec2_public_key != null` | `count = 1`: cria `aws_key_pair` com `key_name = "${project_name}-key"` |
| `var.ec2_public_key == null` | `count = 0`: não cria nada; usa `var.existing_key_name` |
| Ambos fornecidos | Precondition falha: `"Informe apenas uma opção de key pair: ec2_public_key OU existing_key_name."` |
| Nenhum fornecido | Instância criada sem key pair (`key_name = null`); acesso SSH por chave indisponível |

**Local `key_name`:**
```hcl
key_name = length(aws_key_pair.this) > 0 ? aws_key_pair.this[0].key_name : var.existing_key_name
```

---

### 5. Local `user_data` — geração via `templatefile()` e `base64gzip`

O `user_data` é gerado em tempo de plan a partir do template `user_data.sh` com as variáveis abaixo. Apenas **nomes** de parâmetros SSM são interpolados; os valores das senhas **nunca** aparecem no `user_data`.

| Variável de template | Origem | Descrição |
|---|---|---|
| `aws_region` | `var.aws_region` | Região AWS (SSM e bundle CA RDS) |
| `rds_address` | `var.rds_address` | Hostname do RDS (sem porta) |
| `rds_port` | `var.rds_port` | Porta PostgreSQL (5432) |
| `db_name` | `var.db_name` | Nome do banco de dados |
| `db_username` | `var.db_username` | Usuário master do RDS (sensitive) |
| `db_password_param` | `var.db_password_ssm_parameter_name` | **Nome** do parâmetro SSM da senha do banco |
| `admin_password_param` | `aws_ssm_parameter.moodle_admin_password.name` | **Nome** do parâmetro SSM da senha do admin |
| `admin_user` | `var.moodle_admin_user` | Usuário administrador do Moodle |
| `admin_email` | `var.moodle_admin_email` | E-mail do administrador |
| `site_fullname` | `var.moodle_site_fullname` | Nome completo do site |
| `site_shortname` | `var.moodle_site_shortname` | Nome curto do site |
| `compose_version` | `var.docker_compose_version` | Versão do plugin Docker Compose v2 |
| `dockerfile_b64gz` | `base64gzip(file("docker/Dockerfile"))` | Dockerfile comprimido (gzip + Base64) |

**Precondition de tamanho:**
```
length(base64encode(local.user_data)) <= 21844
```
Garante que o `user_data` não exceda 16.383 bytes antes da codificação Base64 (limite da AWS). Tamanho atual: 14.090 bytes medidos no plan com valores de exemplo.

---

### 6. `aws_instance.this`

Instância EC2 principal que hospeda o Moodle em Docker.

| Atributo | Valor |
|---|---|
| `ami` | `data.aws_ami.al2023.id` |
| `instance_type` | `t3.medium` |
| `subnet_id` | `var.public_subnet_id` (subnet pública A, `10.0.1.0/24`) |
| `vpc_security_group_ids` | `[var.ec2_security_group]` |
| `associate_public_ip_address` | `true` |
| `iam_instance_profile` | `data.aws_iam_instance_profile.lab_role.name` |
| `key_name` | `local.key_name` |
| `credit_specification.cpu_credits` | `"standard"` |
| `metadata_options.http_tokens` | `"required"` (IMDSv2 obrigatório) |
| `metadata_options.http_endpoint` | `"enabled"` |
| `metadata_options.http_put_response_hop_limit` | `1` (bloqueia contêineres) |
| `root_block_device.volume_size` | `20` GiB |
| `root_block_device.volume_type` | `gp3` |
| `root_block_device.encrypted` | `true` |
| `root_block_device.delete_on_termination` | `true` |
| `user_data` | `local.user_data` |
| `user_data_replace_on_change` | `true` |
| Tags | `Name = "${project_name}-ec2"` + tags padrão da raiz |

**Preconditions avaliadas no plan:**
1. Tamanho do `user_data` ≤ 16 KiB (via Base64).
2. Exclusividade entre `ec2_public_key` e `existing_key_name`.

---

### 7. `user_data.sh` — Bootstrap da EC2

Script executado pelo cloud-init apenas no primeiro boot. Configurações gerais: `set -euo pipefail; umask 077`. Log em `/var/log/moodle-bootstrap.log` via `tee`. Sem `set -x`. Sem impressão de valores secretos.

| Passo | Entrada | Saída / Efeito | Condição de Erro |
|---|---|---|---|
| 1 — Docker | Repositórios dnf do AL2023 | Docker ≥ 24 instalado e ativo | Versão < 24 → `exit 1` |
| 2 — Compose v2 | GitHub Releases (`$COMPOSE_VERSION`) | Plugin em `/usr/local/lib/docker/cli-plugins/docker-compose` (0755) | SHA-256 inválido → `sha256sum -c` falha com `set -e` → `exit` não-zero |
| 3 — Preparação | `dockerfile_b64gz` (template), `truststore.pki.rds.amazonaws.com` | `/opt/moodle/Dockerfile` (0644), `/opt/moodle/certs/rds-ca.pem` (0644) | Falha no `curl` → `set -e` → `exit` não-zero |
| 4 — DNS público | IMDSv2 (token PUT + GET `public-hostname`) | `PUBLIC_DNS` disponível para `--wwwroot` | DNS vazio → `exit 1` |
| 5 — Build da imagem | `/opt/moodle/Dockerfile`, Docker Hub (`php:8.1-apache`), `download.moodle.org` | Imagem `moodle-aws:4.1` local | Falha no build → `set -e` → `exit` não-zero |
| 6 — Compose | Variáveis de ambiente do script | `/opt/moodle/docker-compose.yml` (0644) | — |
| 7 — Aguarda RDS | `$DB_HOST:$DB_PORT` via `/dev/tcp` | RDS acessível | 90 tentativas × 10s sem resposta → `exit 1` |
| 8 — Instala Moodle | SSM (LabRole), `$INSTALL_ENV` (0600), volumes Docker | Moodle instalado; `config.php` (0640, www-data); marcador criado; `$INSTALL_ENV` removido | Falha SSM → `exit 1`; `config.php` sem marcador → `exit 1`; `install.php` falha → `set -e` + `trap EXIT` remove `$INSTALL_ENV` |
| 9 — Compose up | `/opt/moodle/docker-compose.yml` | Contêiner Moodle rodando com `restart: unless-stopped` | Falha no `docker compose up` → `set -e` → `exit` não-zero |
| 10 — Verificação HTTP | `http://localhost/login/index.php` | HTTP 200 confirmado | 30 tentativas × 10s sem 200 → `exit 1` com último código HTTP |

**Idempotência:**

| Estado do sistema de arquivos | Comportamento do passo 8 |
|---|---|
| Marcador `/var/moodledata/.moodle-install-complete` presente | Pula instalação, registra "Moodle já instalado" |
| `config.php` presente **sem** marcador | Registra "instalação interrompida" + `exit 1` (sem apagar dados) |
| Nenhum dos dois | Executa instalação completa |

**Disponibilidade após reboot:** o cloud-init não reexecuta o `user_data.sh` em reboots normais. A disponibilidade é mantida pela política `restart: unless-stopped` do Docker Compose, que reinicia o contêiner automaticamente após o daemon Docker inicializar.

---

### 8. `docker/Dockerfile`

Constrói a imagem `moodle-aws:4.1` usada tanto no ambiente local quanto na EC2 na AWS.

| Etapa | Detalhe |
|---|---|
| Imagem base | `php:8.1-apache` |
| Dependências de sistema (`apt-get`, 1 instrução) | `pkg-config libonig-dev libzip-dev libicu-dev libpq-dev libpng-dev libjpeg-dev libsodium-dev libxml2-dev libcurl4-openssl-dev curl unzip git` |
| Extensões PHP (`docker-php-ext-install`, 1 instrução) | `gd` (com `--with-jpeg`), `mbstring`, `curl`, `zip`, `simplexml`, `intl`, `pdo_pgsql`, `pgsql`, `opcache`, `sodium` |
| OPcache (`opcache-recommended.ini`) | `enable=1`, `memory_consumption=256`, `interned_strings_buffer=16`, `max_accelerated_files=10000`, `revalidate_freq=60`, `use_cwd=1` |
| PHP (`moodle-recommended.ini`) | `max_input_vars=5000`, `post_max_size=128M`, `upload_max_filesize=128M`, `memory_limit=256M`, `max_execution_time=300` |
| Moodle 4.1 | `curl https://download.moodle.org/download.php/direct/stable401/moodle-latest-401.tgz` → extrai em `/var/www/html`, `chown -R www-data:www-data` |
| `moodledata` | `mkdir /var/moodledata`, `chown www-data`, `chmod 0770` |
| Symlink e módulo Apache | `ln -s /var/moodledata /var/www/moodledata`, `a2enmod rewrite` |
| `EXPOSE` | `80` |

Extensões validadas localmente por build direto da imagem (tag separada `moodle-dockerfile-check:e7`; código de saída 0 em 243 s). A imagem gerada na EC2 é a mesma usada no ambiente local (`docker/docker-compose.yml` local aponta para o mesmo `Dockerfile`).

---

### 9. Outputs do Módulo

| Output | Valor | Sensitive | Descrição |
|---|---|---|---|
| `public_ip` | `aws_instance.this.public_ip` | Não | IP público da EC2 (exigido pela rubrica) |
| `public_dns` | `aws_instance.this.public_dns` | Não | DNS público da EC2 (exigido pela rubrica) |
| `ec2_public_ip` | `aws_instance.this.public_ip` | Não | IP público da EC2 (alias) |
| `ec2_public_dns` | `aws_instance.this.public_dns` | Não | DNS público da EC2 (alias) |
| `ec2_instance_id` | `aws_instance.this.id` | Não | ID da instância EC2 |
| `moodle_url` | `"http://${aws_instance.this.public_dns}"` | Não | URL de acesso ao Moodle |
| `moodle_admin_password_ssm_parameter_name` | `aws_ssm_parameter.moodle_admin_password.name` | Não | Nome do parâmetro SSM (valor não exposto) |

---

### 10. Interfaces com Módulos Upstream

| Módulo fornecedor | Output específico | Variável destino no `compute` | Recurso que consome |
|---|---|---|---|
| `networking` | `public_subnet_id` (← `aws_subnet.public.id`) | `var.public_subnet_id` | `aws_instance.this.subnet_id` |
| `networking` | `ec2_security_group_id` (← `aws_security_group.ec2.id`) | `var.ec2_security_group` | `aws_instance.this.vpc_security_group_ids` |
| `database` | `rds_address` (← `aws_db_instance.this.address`) | `var.rds_address` | Interpolado em `local.user_data` → `DB_HOST` |
| `database` | `rds_port` (← `aws_db_instance.this.port`) | `var.rds_port` | Interpolado em `local.user_data` → `DB_PORT` |
| `database` | `db_name` (← `aws_db_instance.this.db_name`) | `var.db_name` | Interpolado em `local.user_data` → `DB_NAME` |
| `database` | `db_username` (← `aws_db_instance.this.username`, sensitive) | `var.db_username` | Interpolado em `local.user_data` → `DB_USER` |
| `database` | `db_password_ssm_parameter_name` (← `aws_ssm_parameter.db_password.name`) | `var.db_password_ssm_parameter_name` | Interpolado em `local.user_data` → `DB_PASSWORD_PARAM` |

As dependências são entre **recursos específicos**, não entre módulos inteiros. O `aws_instance.this` só é criado após o RDS e os dois parâmetros SSM estarem disponíveis (dependências implícitas via atributos interpolados).

---

## Data Models

### Variáveis Recebidas dos Módulos Upstream

| Variável | Tipo | Sensitive | Descrição |
|---|---|---|---|
| `project_name` | `string` | Não | Prefixo dos nomes dos recursos |
| `aws_region` | `string` | Não | Região AWS (`us-east-1`) |
| `public_subnet_id` | `string` | Não | ID da subnet pública onde a EC2 é criada |
| `ec2_security_group` | `string` | Não | ID do Security Group da EC2 |
| `rds_address` | `string` | Não | Hostname do RDS (sem porta) |
| `rds_port` | `number` | Não | Porta PostgreSQL no RDS (5432) |
| `db_name` | `string` | Não | Nome do banco de dados do Moodle |
| `db_username` | `string` | Sim | Usuário master do RDS |
| `db_password_ssm_parameter_name` | `string` | Não | Nome do parâmetro SSM com a senha do banco |

### Variáveis de Configuração da Instância

| Variável | Tipo | Default | Sensitive | Ephemeral | Validação |
|---|---|---|---|---|---|
| `instance_profile_name` | `string` | `"LabInstanceProfile"` | Não | Não | — |
| `existing_key_name` | `string` | `null` | Não | Não | — |
| `ec2_public_key` | `string` | `null` | Sim | Não | — |
| `docker_compose_version` | `string` | `"v2.29.7"` | Não | Não | `^v2\.[0-9]+\.[0-9]+$` |

### Variáveis do Moodle

| Variável | Tipo | Default | Sensitive | Ephemeral | Validação |
|---|---|---|---|---|---|
| `moodle_admin_user` | `string` | `"admin"` | Não | Não | `^[a-z][a-z0-9_.-]{2,49}$` |
| `moodle_admin_email` | `string` | `"admin@example.com"` | Não | Não | `^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$` |
| `moodle_site_fullname` | `string` | `"Moodle DevOps UNIFAAT"` | Não | Não | `^[A-Za-z0-9 ._-]{3,80}$` |
| `moodle_site_shortname` | `string` | `"moodle"` | Não | Não | `^[A-Za-z0-9_-]{2,30}$` |
| `moodle_admin_password` | `string` | — (sem default) | Sim | Sim | Comprimento 12–128; charset `[!-~]`; ≥1 maiúscula, ≥1 minúscula, ≥1 dígito, ≥1 símbolo |
| `moodle_admin_password_version` | `number` | `1` | Não | Não | — (incrementar para trocar senha no SSM) |

### Parâmetros SSM Criados pelo Módulo

| Nome do parâmetro | Tipo SSM | Argumento de gravação | Output exposto |
|---|---|---|---|
| `/${project_name}/moodle/admin_password` | `SecureString` | `value_wo` (write-only) | `moodle_admin_password_ssm_parameter_name` |

> O módulo `database` cria separadamente `/${project_name}/db/password`, cujo nome chega ao `compute` via `var.db_password_ssm_parameter_name`.

### Volumes Docker

| Nome | Ponto de montagem no contêiner | Tipo | Escopo de Persistência |
|---|---|---|---|
| `moodle_html` | `/var/www/html` | Externo (`external: true`) | Volume Docker no EBS raiz (20 GiB, gp3); **perdido** na terminação da instância |
| `moodle_data` | `/var/moodledata` | Externo (`external: true`) | Volume Docker no EBS raiz (20 GiB, gp3); **perdido** na terminação da instância |

Os volumes são criados na primeira execução do `docker run` pelo `install.php` (passo 8) e reutilizados pelo `docker compose up` (passo 9) e em reboots subsequentes.

---

## Correctness Properties

*Uma propriedade é uma característica ou comportamento que deve ser verdadeiro em todas as execuções válidas de um sistema — essencialmente, uma afirmação formal sobre o que o sistema deve fazer. Propriedades servem como ponte entre especificações legíveis por humanos e garantias de corretude verificáveis automaticamente.*

As propriedades abaixo aplicam-se à lógica de validação de variáveis do módulo Terraform, que é pura e determinística: dado um valor de entrada, o critério de aceitação ou rejeição é fixo e independente de estado externo. O framework de testes de propriedade escolhido é **Hypothesis** (Python), já presente no ambiente (`.hypothesis/` no repositório).

### Property 1: Validação completa e consistente da senha do administrador

*Para qualquer* string gerada como senha do administrador, a lógica de validação deve aceitar exatamente as strings que satisfazem **todas** as condições simultaneamente: comprimento entre 12 e 128 caracteres, apenas caracteres ASCII imprimíveis sem espaço (`[!-~]`, i.e., codepoints 33–126), pelo menos uma letra maiúscula, pelo menos uma letra minúscula, pelo menos um dígito e pelo menos um símbolo (caractere não alfanumérico dentro do charset). Nenhuma senha inválida deve ser aceita; nenhuma senha válida deve ser rejeitada.

**Validates: Requirements 12.6, 12.7**

### Property 2: Validação do formato da versão do Docker Compose

*Para qualquer* string gerada como versão do Docker Compose, a lógica de validação deve aceitar exatamente as strings no formato `v2.X.Y` (onde X e Y são inteiros não negativos, sem zeros à esquerda além do próprio zero) e rejeitar todas as demais (ex.: `v3.0.0`, `2.29.7` sem prefixo, `v2.29` incompleto, `v2.29.7.1` com quatro partes).

**Validates: Requirements 12.1**

### Property 3: Validação do formato de e-mail do administrador

*Para qualquer* string gerada como e-mail do administrador, a lógica de validação deve aceitar exatamente as strings que correspondem ao padrão `^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$` e rejeitar as demais (ex.: strings sem `@`, sem domínio, com TLD de menos de dois caracteres, vazias).

**Validates: Requirements 12.3**

---

## Error Handling

Cada condição de erro do módulo está documentada abaixo com sua origem, condição de disparo, comportamento e onde o operador pode observá-la.

| # | Origem | Condição | Comportamento | Visibilidade |
|---|---|---|---|---|
| 1 | `lifecycle.precondition` na `aws_instance` | `length(base64encode(local.user_data)) > 21844` (> 16 KiB antes de Base64) | `terraform plan` falha com: `"O user_data renderizado excede 16 KiB (limite da AWS antes da codificação Base64)."` | Saída do `terraform plan` / `apply` |
| 2 | `lifecycle.precondition` na `aws_instance` | `ec2_public_key != null` **e** `existing_key_name != null` | `terraform plan` falha com: `"Informe apenas uma opção de key pair: ec2_public_key OU existing_key_name."` | Saída do `terraform plan` / `apply` |
| 3 | `data.aws_ami.al2023` | Nenhuma AMI corresponde aos filtros na região | `terraform plan` falha com erro do data source: "Your query returned no results." | Saída do `terraform plan` |
| 4 | `data.aws_iam_instance_profile.lab_role` | Instance profile `LabInstanceProfile` não encontrado na conta | `terraform plan` falha com erro do data source (NoSuchEntity) | Saída do `terraform plan` |
| 5 | `user_data.sh` — Passo 1 | Docker instalado com versão < 24 | `log "ERRO: Docker $DOCKER_VERSION < 24"` + `exit 1` | `/var/log/moodle-bootstrap.log`, `/var/log/cloud-init-output.log` |
| 6 | `user_data.sh` — Passo 2 | Checksum SHA-256 do plugin Docker Compose inválido | `sha256sum -c` falha; `set -euo pipefail` propaga → `exit` não-zero | `/var/log/moodle-bootstrap.log`, `/var/log/cloud-init-output.log` |
| 7 | `user_data.sh` — Passo 4 | DNS público vazio ao consultar IMDSv2 | `log "ERRO: DNS público não disponível (verifique enable_dns_hostnames e IP público)"` + `exit 1` | `/var/log/moodle-bootstrap.log` |
| 8 | `user_data.sh` — Passo 7 | RDS inacessível após 90 tentativas (15 min) | `log "ERRO: banco inacessível após 15 minutos"` + `exit 1` | `/var/log/moodle-bootstrap.log` |
| 9 | `user_data.sh` — Passo 8 | Falha na leitura do parâmetro SSM da senha do banco | `log "ERRO: falha ao ler $DB_PASSWORD_PARAM (verifique ssm:GetParameter/kms:Decrypt na LabRole)"` + `exit 1` | `/var/log/moodle-bootstrap.log` |
| 10 | `user_data.sh` — Passo 8 | Falha na leitura do parâmetro SSM da senha do admin | `log "ERRO: falha ao ler $ADMIN_PASSWORD_PARAM (verifique ssm:GetParameter/kms:Decrypt na LabRole)"` + `exit 1` | `/var/log/moodle-bootstrap.log` |
| 11 | `user_data.sh` — Passo 8 | `config.php` presente sem marcador de instalação | `log "ERRO: config.php existe, mas a instalação não foi concluída. Verifique este log e o banco antes de reinstalar."` + `exit 1` (sem apagar dados) | `/var/log/moodle-bootstrap.log` |
| 12 | `user_data.sh` — Passo 8 | `install.php` termina com código não-zero | `set -e` propaga o código de saída; `trap EXIT` remove `$INSTALL_ENV`; `config.php` fica sem marcador (detectado pelo erro 11 em nova execução) | `/var/log/moodle-bootstrap.log` |
| 13 | `user_data.sh` — Passo 10 | Moodle não responde HTTP 200 em 30 tentativas (5 min) | `log "ERRO: Moodle não respondeu HTTP 200 em 5 minutos (último código: $CODE)"` + `exit 1` | `/var/log/moodle-bootstrap.log` |

**Visibilidade geral dos erros do bootstrap:**

Quando o `user_data.sh` termina com `exit` não-zero, o cloud-init registra o estado `error` em:
- `/var/log/cloud-init-output.log` — saída completa do script.
- `/var/log/cloud-init.log` — eventos de ciclo de vida do cloud-init.
- `cloud-init status --long` — estado final e mensagem de erro (executar na instância via SSH ou SSM Session Manager).

O arquivo de ambiente temporário `$INSTALL_ENV` (que contém as senhas lidas do SSM) é removido via `trap 'rm -f "$INSTALL_ENV"' EXIT`, independentemente de o script terminar com sucesso ou falha.

---

## Testing Strategy

A estratégia de testes é organizada em três grupos: testes já executados, testes a executar antes do `apply` e testes a executar após o `apply`.

### Testes Locais (Já Executados)

| Teste | Resultado | Artefato de evidência |
|---|---|---|
| `terraform validate` | ✅ Aprovado | Registrado no `architecture-design.md` |
| `terraform plan` com 21 recursos + credenciais AWS reais | ✅ Aprovado | Plan confirmou AMI `ami-0f89c34c58de6af79`, `LabInstanceProfile`, `key_name = "vockey"`, outputs `vpc_id`, `rds_endpoint`, `ec2_public_dns` |
| Inspeção estática: preconditions, validações de variáveis, lógica do `user_data.sh` | ✅ Aprovado | Revisão do código-fonte |
| Build local do `Dockerfile` (tag `moodle-dockerfile-check:e7`) | ✅ Aprovado | Código de saída 0 em 243 s; extensões PHP e permissões verificadas |
| `terraform validate` do workflow de CI (`terraform-validate.yml`) | ✅ Validado localmente | hadolint sem apontamentos (`docker-lint.yml`) |

### Testes Propostos — Terraform (Antes do `apply`)

**Testes de conformidade de configuração:**

1. **`terraform plan` com 23 recursos** (configuração atual, com subnet pública B): confirmar que o plano lista 23 recursos a criar, 0 a alterar e 0 a destruir.

2. **Rejeição de variáveis inválidas** — para cada variável com validação, fornecer um valor que viola a regex e confirmar que o `terraform plan` falha com a mensagem de erro correspondente:

| Variável | Exemplo inválido | Mensagem esperada |
|---|---|---|
| `docker_compose_version` | `"2.29.7"` (sem `v`) | `"docker_compose_version deve ser uma versão v2 no formato v2.X.Y."` |
| `moodle_admin_user` | `"ad"` (2 chars) | `"moodle_admin_user: 3 a 50 caracteres..."` |
| `moodle_admin_email` | `"sem-arroba"` | `"moodle_admin_email deve ser um e-mail válido."` |
| `moodle_site_fullname` | `"AB"` (2 chars) | `"moodle_site_fullname: 3 a 80 caracteres..."` |
| `moodle_site_shortname` | `"a"` (1 char) | `"moodle_site_shortname: 2 a 30 caracteres..."` |
| `moodle_admin_password` | `"senhasimples1"` (sem símbolo) | `"moodle_admin_password: 12 a 128 caracteres..."` |

3. **Precondition de key pair**: fornecer simultaneamente `ec2_public_key = "ssh-rsa AAAA..."` e `existing_key_name = "vockey"` → confirmar falha com `"Informe apenas uma opção de key pair: ec2_public_key OU existing_key_name."`.

**Testes de propriedade (PBT com Hypothesis):**

Os testes a seguir são testes de propriedade que validam a lógica de aceitação/rejeição das validações de variáveis. A lógica é extraída dos blocos `validation` do HCL e reimplementada em Python para ser testada com Hypothesis. Cada propriedade deve ser executada com no mínimo 100 exemplos gerados.

> **Framework:** Hypothesis (Python) — já presente no repositório (`pyproject.toml`, diretório `.hypothesis/`).

**Propriedade 1 — Validação completa e consistente da senha do administrador**

```python
# Feature: compute, Property 1: admin password validation
# Validates: Requirements 12.6, 12.7
@given(st.text())
@settings(max_examples=500)
def test_admin_password_validation(password):
    """
    Para qualquer string gerada, a função de validação aceita exatamente as senhas
    que satisfazem todas as condições: 12–128 chars, charset [!-~],
    ≥1 maiúscula, ≥1 minúscula, ≥1 dígito, ≥1 símbolo não-alfanumérico dentro do charset.
    """
    is_valid = (
        12 <= len(password) <= 128
        and bool(re.match(r'^[!-~]+$', password))
        and bool(re.search(r'[A-Z]', password))
        and bool(re.search(r'[a-z]', password))
        and bool(re.search(r'[0-9]', password))
        and bool(re.search(r'[^A-Za-z0-9]', password))
    )
    result = validate_admin_password(password)
    assert result == is_valid
```

**Propriedade 2 — Validação do formato da versão do Docker Compose**

```python
# Feature: compute, Property 2: Docker Compose version format validation
# Validates: Requirements 12.1
@given(st.text())
@settings(max_examples=500)
def test_compose_version_validation(version):
    """
    Para qualquer string gerada, a função de validação aceita exatamente as strings
    no formato v2.X.Y (X e Y inteiros não negativos) e rejeita todas as demais.
    """
    is_valid = bool(re.fullmatch(r'^v2\.[0-9]+\.[0-9]+$', version))
    result = validate_compose_version(version)
    assert result == is_valid
```

**Propriedade 3 — Validação do formato de e-mail do administrador**

```python
# Feature: compute, Property 3: admin email format validation
# Validates: Requirements 12.3
@given(st.text())
@settings(max_examples=500)
def test_admin_email_validation(email):
    """
    Para qualquer string gerada, a função de validação aceita exatamente as strings
    que correspondem ao padrão de e-mail definido na variável moodle_admin_email.
    """
    is_valid = bool(re.fullmatch(r'^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$', email))
    result = validate_admin_email(email)
    assert result == is_valid
```

### Testes Propostos — Bootstrap e Integração (Após `apply`)

Estes testes são executados manualmente (ou via `scripts/health-check.sh`) após o `terraform apply` concluir.

**Verificações de disponibilidade e funcionalidade:**

1. **HTTP 200 no Moodle**: `./scripts/health-check.sh http://<DNS_PÚBLICO>` deve retornar sucesso.
2. **Log de bootstrap**: `/var/log/moodle-bootstrap.log` deve terminar com a mensagem `"Moodle respondendo HTTP 200 em http://$PUBLIC_DNS"` e código de saída 0 no cloud-init.
3. **Marcador de instalação**: `/var/moodledata/.moodle-install-complete` deve existir.
4. **Permissões do `config.php`**: `stat /var/www/html/config.php` deve mostrar `0640` e dono `www-data:www-data` (executar dentro do contêiner via `docker exec`).

**Verificações de segurança:**

5. **Ausência de senha no state**: após `apply`, inspecionar `terraform.tfstate` e confirmar que `moodle_admin_password` e `db_password` **não** aparecem como valores no arquivo (garantido por `value_wo`).
6. **IMDSv2 obrigatório**: na EC2, executar `curl -s http://169.254.169.254/latest/meta-data/` sem token deve retornar HTTP 401.
7. **Hop limit bloqueia contêineres**: dentro do contêiner Moodle, `curl http://169.254.169.254/latest/meta-data/` deve falhar com timeout (hop limit = 1 impede o tráfego via bridge do Docker).
8. **Permissões SSM**: confirmar que a LabRole permite `ssm:GetParameter` com descriptografia (`kms:Decrypt`) para os dois parâmetros criados.

**Verificações de configuração do Docker:**

9. **Docker ≥ 24**: `docker version --format '{{.Server.Version}}'` na EC2 deve mostrar versão 24 ou superior.
10. **Docker Compose v2**: `docker compose version` na EC2 deve mostrar `v2.29.7` ou versão configurada.

**Verificações de idempotência e reboot:**

11. **Idempotência no reboot**: após reboot da instância, Moodle responde HTTP 200 sem reexecutar o `user_data.sh` (marcador presente; `cloud-init status` mostra `done` sem nova execução; `install.php` não aparece no log após o reboot).
12. **TLS com o RDS**: verificar que a conexão ao RDS usa TLS `verify-full`. Uma opção é inspecionar os logs do PostgreSQL no RDS (ativando `log_connections`) ou testar com `psql "host=$RDS_HOST sslmode=verify-full sslrootcert=rds-ca.pem ..."` a partir da instância.
