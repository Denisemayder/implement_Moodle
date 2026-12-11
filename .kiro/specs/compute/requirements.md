# Requirements Document

## Introduction

O módulo `compute` provisiona a camada de computação da solução Moodle na AWS: uma instância EC2 Amazon Linux 2023 (`t3.medium`) com Docker, que constrói a imagem Moodle 4.1 a partir do `Dockerfile` do projeto e executa a instalação automatizada via `user_data.sh`.

O módulo é composto pelos seguintes arquivos Terraform:
- `terraform/modules/compute/main.tf` — recursos AWS e dados locais.
- `terraform/modules/compute/variables.tf` — entradas com validações.
- `terraform/modules/compute/outputs.tf` — saídas expostas à raiz.
- `terraform/modules/compute/user_data.sh` — script de bootstrap da EC2.

**Histórico de validações:**

| Validação | Status |
|---|---|
| `terraform validate` | ✅ Aprovado sem erros |
| `terraform plan` completo com **21 recursos** (versão anterior) | ✅ Executado com sucesso usando credenciais AWS reais; AMI AL2023 e LabInstanceProfile foram resolvidos corretamente |
| `terraform plan` com **23 recursos** (configuração atual) | ⏳ Pendente — não executado ainda |
| `terraform apply` e execução real na AWS | ⏳ Pendente |

---

## Glossary

- **AMI** (*Amazon Machine Image*): imagem de disco que contém o sistema operacional e os pacotes pré-instalados usados para inicializar uma instância EC2.
- **Bootstrap**: processo de inicialização automatizada da instância EC2, executado pelo `user_data.sh` apenas no primeiro boot via cloud-init.
- **cloud-init**: serviço de inicialização de instâncias em nuvem que executa o `user_data` apenas no primeiro boot por padrão.
- **Docker Compose v2**: plugin da CLI do Docker (`docker compose`) que gerencia serviços multi-contêiner definidos em `docker-compose.yml`.
- **EC2** (*Elastic Compute Cloud*): serviço de computação virtual da AWS que fornece instâncias configuráveis.
- **IMDSv2** (*Instance Metadata Service v2*): versão segura do serviço de metadados da EC2 que exige token de sessão para acesso.
- **Instance Profile**: recurso IAM que associa uma IAM Role a uma instância EC2, permitindo que ela acesse serviços AWS sem credenciais estáticas.
- **LabInstanceProfile**: instance profile pré-existente do AWS Learner Lab associado à `LabRole`, usado via data source (sem criação de recursos IAM).
- **LabRole**: IAM Role pré-configurada no AWS Learner Lab com as permissões necessárias (SSM, ECR, etc.). Não pode ser criada pelo aluno.
- **Marcador de instalação**: arquivo `/var/moodledata/.moodle-install-complete` criado ao término bem-sucedido da instalação do Moodle; usado para garantir idempotência do bootstrap.
- **Moodle**: LMS (*Learning Management System*) de código aberto, versão 4.1, instalado via `admin/cli/install.php`.
- **RDS** (*Relational Database Service*): serviço gerenciado de banco de dados da AWS; neste projeto, executa PostgreSQL 15 na subnet privada.
- **SecureString**: tipo de parâmetro do SSM Parameter Store que armazena valores cifrados com KMS.
- **SSM Parameter Store** (*Systems Manager Parameter Store*): serviço da AWS para armazenar, criptografar e recuperar parâmetros de configuração e segredos.
- **user_data**: script de inicialização injetado na instância EC2 pelo Terraform e executado pelo cloud-init apenas no primeiro boot. Recebe apenas **nomes** dos parâmetros SSM; os valores das senhas são lidos em runtime dentro da própria instância.
- **value_wo** (*write-only value*): atributo Terraform (≥ 1.11) que grava um valor sem armazená-lo no state nem exibi-lo no plano, usado para senhas.

---

## Requirements

---

### Requisito 1 — Seleção da AMI Amazon Linux 2023

**User Story:** Como operador de infraestrutura, quero que a instância EC2 use sempre a AMI mais recente do Amazon Linux 2023 publicada pela Amazon, para que o sistema operacional esteja atualizado e compatível com o Docker 24+.

#### Critérios de Aceitação

1. THE `aws_ami` data source SHALL buscar a AMI mais recente (`most_recent = true`) cujo nome corresponda ao padrão `al2023-ami-2023.*-x86_64`, com arquitetura `x86_64` e tipo de virtualização `hvm`, restrita à conta `amazon`.
2. WHEN o `terraform plan` é executado, THE módulo `compute` SHALL resolver o ID da AMI AL2023 sem erros, conforme confirmado no plano com 21 recursos executado com credenciais AWS reais.
3. IF nenhuma AMI corresponder aos filtros definidos, THEN THE Terraform SHALL falhar na fase de plan com mensagem de erro indicando que nenhum resultado foi encontrado pelo data source.
4. THE AMI selecionada SHALL ser compatível com instâncias `t3.medium` e com o Docker 24+ instalado via `dnf`.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Filtros da AMI no código | ✅ (`terraform validate`) | ✅ (plan com 21 recursos) |
| Resolução do ID da AMI | — | ✅ (plan com 21 recursos) |
| Falha com filtros inválidos | ✅ (inspeção do código) | ⏳ Pendente |
| Compatibilidade t3.medium + Docker 24+ | — | ⏳ Pendente (`apply`) |

---

### Requisito 2 — Instance Profile do Learner Lab (sem criação de IAM)

**User Story:** Como operador no AWS Learner Lab, quero que a instância EC2 receba a `LabRole` via instance profile pré-existente, para que ela possa acessar o SSM e outros serviços AWS sem que o Terraform tente criar recursos IAM (bloqueados no Learner Lab).

#### Critérios de Aceitação

1. THE módulo `compute` SHALL obter o instance profile `LabInstanceProfile` exclusivamente via `data "aws_iam_instance_profile"`, sem declarar nenhum recurso `aws_iam_role`, `aws_iam_policy`, `aws_iam_role_policy` ou `aws_iam_instance_profile`.
2. WHEN o `terraform plan` é executado com credenciais reais, THE data source `aws_iam_instance_profile` SHALL resolver o `LabInstanceProfile` sem erros de permissão, conforme confirmado no plano com 21 recursos.
3. THE atributo `iam_instance_profile` da instância EC2 SHALL receber o valor `data.aws_iam_instance_profile.lab_role.name`.
4. IF o instance profile `LabInstanceProfile` não existir na conta, THEN THE Terraform SHALL falhar na fase de plan com erro de data source não encontrado.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Ausência de recursos IAM no código | ✅ (`terraform validate`) | — |
| Resolução do LabInstanceProfile | — | ✅ (plan com 21 recursos) |
| Associação à instância EC2 | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Falha com profile inexistente | — | ⏳ Pendente |

---

### Requisito 3 — Senha do Administrador no SSM Parameter Store

**User Story:** Como operador de segurança, quero que a senha do administrador do Moodle seja armazenada no SSM Parameter Store como `SecureString` sem nunca aparecer no state ou no plano do Terraform, e que o `user_data.sh` receba apenas o **nome** do parâmetro SSM (não o valor da senha), para que as credenciais sejam obtidas em runtime diretamente pelo sistema operacional da EC2.

#### Critérios de Aceitação

1. THE módulo `compute` SHALL criar o parâmetro SSM `/${project_name}/moodle/admin_password` do tipo `SecureString` usando `value_wo` e `value_wo_version`, de forma que o valor da senha não seja armazenado no state nem exibido no plano.
2. THE `user_data.sh` SHALL receber pela interpolação do `templatefile()` apenas o **nome** do parâmetro SSM (`admin_password_param`), nunca o valor da senha.
3. WHEN o bootstrap da EC2 é executado, THE `user_data.sh` SHALL ler a senha em runtime com `aws ssm get-parameter --region "$REGION" --name "$ADMIN_PASSWORD_PARAM" --with-decryption --query Parameter.Value --output text`, usando as credenciais temporárias da `LabRole` via IMDSv2.
4. IF a leitura do parâmetro SSM falhar (permissão ou parâmetro inexistente), THEN THE `user_data.sh` SHALL registrar a mensagem de erro no log e encerrar com código de saída diferente de zero.
5. THE arquivo de ambiente temporário `$INSTALL_ENV` que contém as senhas lidas do SSM SHALL ser criado com `install -m 0600` e removido automaticamente via `trap EXIT`, garantindo que não persista no sistema de arquivos após a instalação.
6. THE argumento `--dbpass` passado ao `admin/cli/install.php` SHALL ser transmitido via `--env-file` ao `docker run`, de modo que o valor da senha não apareça nos argumentos registrados pelo Docker no log do host; o valor pode aparecer no `ps` **dentro** do container durante a execução do `sh -c` interno.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| `value_wo` no recurso SSM | ✅ (inspeção do código) | ✅ (plan com 21 recursos) |
| `user_data.sh` recebe nome, não valor | ✅ (inspeção do código) | — |
| Leitura SSM em runtime via LabRole | — | ⏳ Pendente (`apply`) |
| Falha na leitura SSM | — | ⏳ Pendente (`apply`) |
| Remoção do arquivo de env temporário | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Senha via `--env-file` | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |

---

### Requisito 4 — Gestão do Key Pair de Acesso SSH

**User Story:** Como operador, quero poder acessar a instância EC2 via SSH usando um key pair existente ou criando um novo a partir de uma chave pública, para que eu tenha flexibilidade conforme o ambiente (Learner Lab usa `vockey`; outros ambientes usam chave própria).

#### Critérios de Aceitação

1. THE módulo `compute` SHALL criar um `aws_key_pair` com `count = 1` WHEN `var.ec2_public_key` não for nulo, e com `count = 0` WHEN `var.ec2_public_key` for nulo.
2. THE instância EC2 SHALL usar `local.key_name`, que será o nome do key pair criado (caso `ec2_public_key` seja fornecido) ou o valor de `var.existing_key_name` (caso contrário).
3. IF ambos `ec2_public_key` e `existing_key_name` forem fornecidos simultaneamente, THEN THE Terraform SHALL falhar na fase de plan com a mensagem do `lifecycle.precondition`: `"Informe apenas uma opção de key pair: ec2_public_key OU existing_key_name."`.
4. WHERE `existing_key_name` for `null` e `ec2_public_key` for `null`, THE instância EC2 SHALL ser criada sem key pair associado (`key_name = null`), impossibilitando o acesso SSH por chave.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Lógica condicional de criação do key pair | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Uso de `existing_key_name` (ex.: `vockey`) | — | ⏳ Pendente (`apply`) |
| Precondition com ambas as opções | ✅ (`terraform validate`) | ⏳ Pendente (`plan`) |
| Instância sem key pair | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |

---

### Requisito 5 — Instância EC2 com Configuração de Segurança

**User Story:** Como operador de segurança, quero que a instância EC2 seja configurada com IMDSv2 obrigatório, volume raiz cifrado e hop limit igual a 1 nos metadados, para que as credenciais da `LabRole` não sejam acessíveis por contêineres Docker e o volume EBS esteja protegido.

#### Critérios de Aceitação

1. THE instância EC2 SHALL ser do tipo `t3.medium` na subnet pública (`var.public_subnet_id`), com IP público associado (`associate_public_ip_address = true`).
2. THE instância EC2 SHALL ter `metadata_options` configurado com `http_tokens = "required"` (IMDSv2), `http_endpoint = "enabled"` e `http_put_response_hop_limit = 1`.
3. THE volume raiz da instância EC2 SHALL ser do tipo `gp3`, com 20 GiB, cifrado (`encrypted = true`) e com `delete_on_termination = true`.
4. THE instância EC2 SHALL ter `credit_specification { cpu_credits = "standard" }` para evitar cobranças adicionais do modo `unlimited` em instâncias `t3`.
5. WHEN o tamanho do `user_data` codificado em Base64 exceder 21.844 caracteres (correspondente a 16 KiB antes da codificação), THE Terraform SHALL falhar na fase de plan com a mensagem do `lifecycle.precondition` sobre o limite de 16 KiB.
6. THE instância EC2 SHALL ter `user_data_replace_on_change = true`, de forma que qualquer alteração no `user_data.sh` ou no Dockerfile resulte em recriação da instância no próximo `apply`.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Tipo `t3.medium`, subnet pública, IP público | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| IMDSv2 e hop limit = 1 | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Volume gp3 20 GiB cifrado | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| CPU credits = standard | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Precondition tamanho user_data | ✅ (`terraform validate`) | ⏳ Pendente (`plan`) |
| Recriação com `user_data_replace_on_change` | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |

---

### Requisito 6 — Geração do user_data com templatefile e base64gzip

**User Story:** Como operador, quero que o `user_data.sh` seja gerado com `templatefile()` e que o `Dockerfile` do projeto seja embutido comprimido com `base64gzip`, para que a EC2 receba todas as informações necessárias no boot sem exceder o limite de 16 KiB do user_data e sem depender de acesso externo ao repositório.

#### Critérios de Aceitação

1. THE local `user_data` SHALL ser gerado por `templatefile("${path.module}/user_data.sh", {...})`, interpolando os valores: `aws_region`, `rds_address`, `rds_port`, `db_name`, `db_username`, `db_password_param`, `admin_password_param`, `admin_user`, `admin_email`, `site_fullname`, `site_shortname`, `compose_version` e `dockerfile_b64gz`.
2. THE variável `dockerfile_b64gz` SHALL ser gerada por `base64gzip(file("${path.module}/../../../docker/Dockerfile"))`, comprimindo o Dockerfile em gzip e codificando em Base64.
3. THE `user_data.sh` SHALL decodificar o Dockerfile com `echo "${dockerfile_b64gz}" | base64 -d | gunzip > "$APP_DIR/Dockerfile"` antes do `docker build`.
4. THE tamanho do `user_data` codificado em Base64 SHALL ser menor ou igual a 21.844 caracteres, garantido pelo `lifecycle.precondition` na instância EC2.
5. THE interpolação do `templatefile()` SHALL passar apenas os **nomes** dos parâmetros SSM (`db_password_param`, `admin_password_param`), nunca os valores das senhas.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Geração via `templatefile()` | ✅ (inspeção do código) | — |
| `base64gzip` do Dockerfile | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Decodificação no bootstrap | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Tamanho ≤ 16 KiB (precondition) | ✅ (`terraform validate`) | ⏳ Pendente (`plan`) |
| Nomes SSM, não valores | ✅ (inspeção do código) | — |

---

### Requisito 7 — Outputs do Módulo Compute

**User Story:** Como operador, quero que o módulo `compute` exponha os outputs necessários para acessar o Moodle e gerenciar a instância, para que o módulo raiz e os operadores tenham os endereços e identificadores corretos após o `apply`.

#### Critérios de Aceitação

1. THE módulo `compute` SHALL expor os seguintes outputs: `public_ip`, `public_dns`, `ec2_public_dns`, `ec2_instance_id`, `ec2_public_ip`, `moodle_url` e `moodle_admin_password_ssm_parameter_name`.
2. THE output `moodle_url` SHALL ter o valor `"http://${aws_instance.this.public_dns}"`.
3. THE output `moodle_admin_password_ssm_parameter_name` SHALL expor o nome do parâmetro SSM (`aws_ssm_parameter.moodle_admin_password.name`) sem expor o valor da senha.
4. WHEN o `terraform apply` é concluído, THE outputs `public_ip` e `public_dns` SHALL conter os valores reais atribuídos à instância EC2 pela AWS.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Outputs declarados no código | ✅ (inspeção do código) | — |
| Formato de `moodle_url` | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Nome SSM sem valor | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Valores reais de IP e DNS | — | ⏳ Pendente (`apply`) |

---

### Requisito 8 — Bootstrap: Instalação do Docker

**User Story:** Como operador, quero que o bootstrap da EC2 instale o Docker 24+ via `dnf` e o plugin Docker Compose v2 com verificação de checksum SHA-256, para que o ambiente de contêineres seja confiável e auditável.

#### Critérios de Aceitação

1. WHEN o bootstrap é executado no primeiro boot, THE `user_data.sh` SHALL instalar o Docker usando `dnf install -y docker` e habilitar o serviço com `systemctl enable --now docker`.
2. WHEN o Docker é instalado, THE `user_data.sh` SHALL verificar se a versão do servidor é maior ou igual a 24; IF a versão for inferior a 24, THEN THE `user_data.sh` SHALL registrar o erro no log e encerrar com código de saída diferente de zero.
3. THE `user_data.sh` SHALL instalar o plugin Docker Compose v2 (`docker-compose-linux-x86_64`) a partir de `https://github.com/docker/compose/releases/download/$COMPOSE_VERSION/`, verificando o checksum SHA-256 antes de instalar.
4. IF a verificação de checksum do Docker Compose falhar, THEN THE `user_data.sh` SHALL encerrar com código de saída diferente de zero (comportamento padrão de `sha256sum -c` com `set -euo pipefail`).
5. THE plugin Docker Compose SHALL ser instalado em `/usr/local/lib/docker/cli-plugins/docker-compose` com permissão `0755`.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Lógica de instalação no código | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Verificação de versão Docker ≥ 24 | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Download e verificação SHA-256 | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Falha com checksum inválido | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Permissão e caminho do plugin | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |

---

### Requisito 9 — Bootstrap: Build da Imagem Docker e Configuração TLS

**User Story:** Como operador, quero que o bootstrap construa a imagem Moodle a partir do Dockerfile do projeto e configure o TLS com verificação completa para a conexão com o RDS, para que a aplicação use a imagem correta e a comunicação com o banco seja segura.

#### Critérios de Aceitação

1. WHEN o bootstrap é executado, THE `user_data.sh` SHALL criar o diretório `$APP_DIR/certs` (`/opt/moodle/certs`), decodificar o Dockerfile embutido com `base64 -d | gunzip` e construir a imagem `moodle-aws:4.1` com `docker build -t "$IMAGE" "$APP_DIR"`.
2. THE `user_data.sh` SHALL baixar o bundle de CA do RDS de `https://truststore.pki.rds.amazonaws.com/$REGION/$REGION-bundle.pem` para `$APP_DIR/certs/rds-ca.pem` com `curl -fsSL --retry 5`.
3. THE `docker-compose.yml` gerado no bootstrap SHALL configurar as variáveis de ambiente `PGSSLMODE=verify-full` e `PGSSLROOTCERT=/etc/ssl/rds/rds-ca.pem` no serviço Moodle, e montar `./certs/rds-ca.pem` como volume somente-leitura.
4. THE imagem `moodle-aws:4.1` SHALL conter as extensões PHP: `mbstring`, `curl`, `zip`, `simplexml`, `intl`, `pdo_pgsql`, `pgsql`, `gd` (com suporte a JPEG), `opcache` e `sodium`, com base `php:8.1-apache` expondo a porta 80.
5. THE `docker-compose.yml` SHALL declarar os volumes `moodle_html` e `moodle_data` como externos (`external: true`), com os nomes fixos `moodle_html` e `moodle_data`, para persistência entre reinícios no EBS da instância.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Decodificação e build da imagem | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Download do bundle CA do RDS | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| TLS verify-full no compose | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Extensões PHP no Dockerfile | ✅ (inspeção do código + `docker build` local) | ⏳ Pendente (`apply`) |
| Volumes externos no compose | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |

---

### Requisito 10 — Bootstrap: Instalação Idempotente do Moodle

**User Story:** Como operador, quero que a instalação do Moodle seja idempotente e segura, para que reboots e reexecuções não reinstalem o Moodle nem exponham credenciais, e para que falhas parciais sejam detectadas e sinalizadas.

#### Critérios de Aceitação

1. WHEN o bootstrap é executado e o marcador `/var/moodledata/.moodle-install-complete` já existir, THE `user_data.sh` SHALL pular a instalação e registrar no log que o Moodle já está instalado.
2. WHEN o bootstrap é executado e o `config.php` existir sem o marcador de instalação, THE `user_data.sh` SHALL registrar no log que a instalação anterior foi interrompida e encerrar com código de saída diferente de zero, sem apagar dados.
3. WHEN o bootstrap realiza a instalação pela primeira vez, THE `user_data.sh` SHALL aguardar a disponibilidade do RDS por até 90 tentativas (intervalo de 10 s, timeout de 3 s por tentativa — total de até 15 minutos) antes de iniciar a instalação.
4. WHEN a instalação é concluída com sucesso, THE `user_data.sh` SHALL ajustar as permissões do `config.php` para `chown www-data:www-data` e `chmod 0640`, criar o marcador `/var/moodledata/.moodle-install-complete` e registrar no log a conclusão.
5. THE `config.php` gerado pela instalação do Moodle SHALL conter a senha do banco de dados; isso é uma exigência de funcionamento do Moodle e o arquivo é protegido com `chmod 0640` e `chown www-data:www-data` dentro do container. Essa é a proteção esperada e padrão para o `config.php` do Moodle.
6. WHEN o bootstrap é concluído, THE `user_data.sh` SHALL iniciar os contêineres com `docker compose up -d` e verificar se o Moodle responde com HTTP 200 em até 30 tentativas (intervalo de 10 s — total de até 5 minutos); IF o Moodle não responder, THEN THE `user_data.sh` SHALL encerrar com código de saída diferente de zero.
7. THE cloud-init SHALL executar o `user_data.sh` apenas no **primeiro boot** da instância por padrão; um reboot normal da instância EC2 **não reexecuta o `user_data.sh`**.
8. WHEN a instância EC2 é reiniciada (reboot), THE disponibilidade do Moodle SHALL ser mantida pela política `restart: unless-stopped` configurada no `docker-compose.yml`, que inicia automaticamente o container após o reinício do daemon Docker, sem depender de nova execução do `user_data.sh`.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Idempotência (marcador presente) | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Detecção de instalação interrompida | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Espera pelo RDS (loop 90×10s) | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Permissões do `config.php` e marcador | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| `config.php` contém senha (comportamento esperado) | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| `docker compose up -d` e loop HTTP (30×10s) | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| `user_data.sh` apenas no primeiro boot | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Reboot: `restart: unless-stopped` | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |

---

### Requisito 11 — Obtenção do DNS Público via IMDSv2

**User Story:** Como operador, quero que o bootstrap obtenha o DNS público da instância EC2 via IMDSv2 durante o boot, para que o `wwwroot` do Moodle seja configurado com o endereço real e acessível externamente.

#### Critérios de Aceitação

1. WHEN o bootstrap é executado, THE `user_data.sh` SHALL obter o token IMDSv2 com `curl -fsS -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 300"` e usar o token para consultar `http://169.254.169.254/latest/meta-data/public-hostname`.
2. IF o DNS público não estiver disponível (valor vazio), THEN THE `user_data.sh` SHALL registrar no log que o DNS público não está disponível e encerrar com código de saída diferente de zero.
3. WHEN o DNS público for obtido com sucesso, THE `user_data.sh` SHALL usar o valor como `--wwwroot="http://$PUBLIC_DNS"` na instalação do Moodle.
4. THE hop limit de 1 configurado no `metadata_options` da instância EC2 SHALL impedir que contêineres Docker (que passam por uma camada adicional de roteamento via bridge) acessem o endpoint de metadados IMDSv2.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Lógica de obtenção do token IMDSv2 | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Falha com DNS vazio | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Uso do DNS no `--wwwroot` | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| hop limit bloqueia containers | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |

---

### Requisito 12 — Validações de Entrada do Módulo

**User Story:** Como operador, quero que o módulo `compute` valide suas variáveis de entrada com expressões regulares e restrições de tamanho, para que configurações inválidas sejam rejeitadas pelo Terraform antes de qualquer chamada à API AWS.

#### Critérios de Aceitação

1. THE variável `docker_compose_version` SHALL ser validada pelo padrão `^v2\.[0-9]+\.[0-9]+$`; IF o valor não corresponder, THEN THE Terraform SHALL rejeitar a configuração com mensagem de erro.
2. THE variável `moodle_admin_user` SHALL ser validada pelo padrão `^[a-z][a-z0-9_.-]{2,49}$`; IF o valor não corresponder, THEN THE Terraform SHALL rejeitar a configuração com mensagem de erro.
3. THE variável `moodle_admin_email` SHALL ser validada pelo padrão `^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$`; IF o valor não corresponder, THEN THE Terraform SHALL rejeitar a configuração com mensagem de erro.
4. THE variável `moodle_site_fullname` SHALL ser validada pelo padrão `^[A-Za-z0-9 ._-]{3,80}$`; IF o valor não corresponder, THEN THE Terraform SHALL rejeitar a configuração com mensagem de erro.
5. THE variável `moodle_site_shortname` SHALL ser validada pelo padrão `^[A-Za-z0-9_-]{2,30}$`; IF o valor não corresponder, THEN THE Terraform SHALL rejeitar a configuração com mensagem de erro.
6. THE variável `moodle_admin_password` SHALL ser validada com: comprimento entre 12 e 128 caracteres, caracteres no intervalo ASCII imprimível `[!-~]` (sem espaços), e presença de pelo menos uma letra maiúscula, uma minúscula, um dígito e um símbolo; IF qualquer condição não for satisfeita, THEN THE Terraform SHALL rejeitar a configuração com mensagem de erro.
7. THE variável `moodle_admin_password` SHALL ser declarada com `sensitive = true` e `ephemeral = true`, para que seu valor não apareça nos logs do Terraform nem seja armazenado no state.
8. As validações de variáveis são avaliadas pelo Terraform durante a fase de plan. A ordem exata em relação a chamadas ao provider AWS (data sources) não é garantida pela documentação do Terraform; diferentes versões e configurações podem avaliar data sources e validações em ordem distinta.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Validação `docker_compose_version` | ✅ (`terraform validate`) | — |
| Validação `moodle_admin_user` | ✅ (`terraform validate`) | — |
| Validação `moodle_admin_email` | ✅ (`terraform validate`) | — |
| Validação `moodle_site_fullname` | ✅ (`terraform validate`) | — |
| Validação `moodle_site_shortname` | ✅ (`terraform validate`) | — |
| Validação `moodle_admin_password` | ✅ (`terraform validate`) | — |
| `sensitive` e `ephemeral` na senha | ✅ (inspeção do código) | ✅ (plan com 21 recursos) |

---

### Requisito 13 — Dependências entre Módulos e Ordenação do Apply

**User Story:** Como operador, quero que o Terraform provisione os recursos do módulo `compute` somente após os recursos específicos dos quais ele depende nos módulos `networking` e `database` estarem disponíveis, para que a instância EC2 seja criada com os valores corretos de subnet, security group e endereço do RDS.

#### Critérios de Aceitação

1. THE recurso `aws_instance.this` do módulo `compute` SHALL depender implicitamente do *output* `public_subnet_id` produzido pelo recurso de subnet pública no módulo `networking`, de forma que a instância EC2 só seja criada após a subnet correspondente existir.
2. THE recurso `aws_instance.this` do módulo `compute` SHALL depender implicitamente do *output* `ec2_security_group_id` produzido pelo recurso de security group no módulo `networking`.
3. THE recurso `aws_instance.this` do módulo `compute` SHALL depender implicitamente dos *outputs* `rds_address`, `rds_port`, `db_name`, `db_username` e `db_password_ssm_parameter_name` produzidos pelos recursos correspondentes no módulo `database`.
4. As dependências no grafo do Terraform são entre **recursos específicos**, não entre módulos inteiros; um recurso do módulo `compute` depende de um *output específico* de um recurso do módulo `networking` ou `database` — não do módulo como um todo.
5. Recursos que não possuem dependências entre si — seja dentro do mesmo módulo ou entre módulos diferentes — podem ser provisionados em paralelo pelo Terraform.
6. WHEN o `terraform plan` com 21 recursos foi executado com credenciais reais, THE grafo de dependências SHALL ter sido resolvido corretamente pelo Terraform sem erros de referência circular ou de dependências ausentes.

#### Tabela de Status

| Critério | Validado localmente | Validado na AWS |
|---|---|---|
| Dependência de subnet pública (networking) | ✅ (inspeção do código) | ✅ (plan com 21 recursos) |
| Dependência de security group (networking) | ✅ (inspeção do código) | ✅ (plan com 21 recursos) |
| Dependência de RDS address/port/name/user (database) | ✅ (inspeção do código) | ✅ (plan com 21 recursos) |
| Dependências por recurso, não por módulo | ✅ (inspeção do código) | — |
| Paralelismo de recursos independentes | ✅ (inspeção do código) | ⏳ Pendente (`apply`) |
| Grafo resolvido sem erros no plan | — | ✅ (plan com 21 recursos) |

---

## Propriedades de Corretude (Property-Based Testing)

### Propriedades por Teste de Propriedade (PBT)

---

#### P1 — Validação da Senha do Administrador

**Tipo:** Teste de propriedade (PBT)

**Descrição:** Para qualquer string gerada como senha, a validação do Terraform deve aceitar exatamente as strings que satisfazem todas as condições simultaneamente: comprimento entre 12 e 128 caracteres, apenas caracteres ASCII imprimíveis sem espaço (`[!-~]`), pelo menos uma maiúscula, uma minúscula, um dígito e um símbolo.

**Propriedade verificada:** A validação é completa e consistente — nenhuma senha inválida é aceita e nenhuma senha válida é rejeitada.

**Padrão de corretude:** Invariante (a condição de aceitação não muda com a estrutura da senha, apenas com seu conteúdo).

**Estratégia de geração:**
- Senhas válidas: strings de 12 a 128 caracteres com todos os requisitos satisfeitos.
- Senhas inválidas (exemplos): menos de 12 caracteres, mais de 128 caracteres, com espaço, sem maiúscula, sem dígito, sem símbolo, com caractere fora de `[!-~]`.

---

#### P2 — Validação da Versão do Docker Compose

**Tipo:** Teste de propriedade (PBT)

**Descrição:** Para qualquer string gerada como versão do Docker Compose, a validação deve aceitar exatamente as strings no formato `v2.X.Y` (onde X e Y são inteiros não negativos) e rejeitar todas as demais.

**Propriedade verificada:** A regex `^v2\.[0-9]+\.[0-9]+$` aceita versões válidas e rejeita versões inválidas (ex.: `v3.0.0`, `2.29.7`, `v2.29`, `v2.29.7.1`).

**Padrão de corretude:** Invariante (o critério de aceitação é determinístico para qualquer entrada).

---

#### P3 — Idempotência do Marcador de Instalação

**Tipo:** Teste de propriedade (PBT)

**Descrição:** Independentemente do número de vezes que a lógica de verificação do marcador seja executada, o resultado deve ser o mesmo: se o marcador existir, a instalação é pulada; se não existir e o `config.php` não existir, a instalação é executada.

**Propriedade verificada:** Idempotência — executar a verificação do marcador múltiplas vezes com o mesmo estado do sistema de arquivos produz sempre o mesmo resultado.

**Padrão de corretude:** Idempotência (`f(x) = f(f(x))`).

> **Nota sobre reboot:** Um reboot normal da instância EC2 **não reexecuta o `user_data.sh`** (cloud-init executa apenas no primeiro boot por padrão). Após reboot, a idempotência do marcador é irrelevante para a disponibilidade do Moodle — a continuidade do serviço depende da política `restart: unless-stopped` no `docker-compose.yml`. Os testes de idempotência do marcador e os testes de disponibilidade pós-reboot são cenários distintos e devem ser tratados separadamente.

---

#### P4 — Validação do Formato de E-mail

**Tipo:** Teste de propriedade (PBT)

**Descrição:** Para qualquer string gerada como e-mail, a validação deve aceitar exatamente as strings que correspondem ao padrão `^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$` e rejeitar as demais.

**Propriedade verificada:** A regex aceita e-mails válidos e rejeita e-mails inválidos (ex.: sem `@`, sem domínio, TLD com menos de 2 caracteres).

**Padrão de corretude:** Invariante.

---

### Testes de Integração

---

#### I1 — terraform validate

**Tipo:** Teste de integração (exemplo único)

**Descrição:** O comando `terraform validate` deve concluir sem erros para o módulo `compute` e para a configuração raiz.

**Status:** ✅ Aprovado.

---

#### I2 — terraform plan com variáveis válidas

**Tipo:** Teste de integração (exemplo único)

**Descrição:** O `terraform plan` completo com credenciais AWS reais deve resolver data sources (AMI AL2023, LabInstanceProfile), gerar o plano de criação de recursos e encerrar sem erros.

**Status:**
- Plan com 21 recursos: ✅ Aprovado com credenciais AWS reais.
- Plan com 23 recursos (configuração atual): ⏳ Pendente.

---

#### I3 — Output moodle_url contém DNS público

**Tipo:** Teste de integração (exemplo único)

**Descrição:** Após o `terraform apply`, o output `moodle_url` deve conter uma URL no formato `http://ec2-X-X-X-X.compute-1.amazonaws.com` (ou equivalente na região configurada).

**Status:** ⏳ Pendente (`apply`).

---

#### I4 — HTTP 200 na URL do Moodle após primeiro boot

**Tipo:** Teste de integração (exemplo único)

**Descrição:** Após o `terraform apply` e a conclusão do bootstrap (primeiro boot), a URL `http://<DNS_PÚBLICO>/login/index.php` deve retornar HTTP 200 dentro do tempo limite de 5 minutos verificado pelo `user_data.sh`.

> **Nota sobre reboot:** Este teste valida o comportamento no **primeiro boot**, quando o `user_data.sh` é executado pelo cloud-init. Um reboot posterior da instância EC2 **não reexecuta o `user_data.sh``**; a disponibilidade do Moodle após reboot é verificada pelo comportamento do `restart: unless-stopped` e é um cenário de teste separado.

**Status:** ⏳ Pendente (`apply`).

---

#### I5 — Parâmetro SSM não contém valor no state

**Tipo:** Teste de integração (exemplo único)

**Descrição:** Após o `terraform apply`, o `terraform.tfstate` não deve conter o valor da senha do administrador do Moodle, apenas o nome do parâmetro SSM (garantido pelo uso de `value_wo`).

**Status:** ⏳ Pendente (`apply`).

---

## Dependências e Restrições

### Dependências de Módulos

| Módulo fornecedor | Output específico | Consumidor no módulo `compute` |
|---|---|---|
| `networking` | `public_subnet_id` | `var.public_subnet_id` → `aws_instance.this.subnet_id` |
| `networking` | `ec2_security_group_id` | `var.ec2_security_group` → `aws_instance.this.vpc_security_group_ids` |
| `database` | `rds_address` | `var.rds_address` → interpolado no `user_data.sh` |
| `database` | `rds_port` | `var.rds_port` → interpolado no `user_data.sh` |
| `database` | `db_name` | `var.db_name` → interpolado no `user_data.sh` |
| `database` | `db_username` | `var.db_username` → interpolado no `user_data.sh` |
| `database` | `db_password_ssm_parameter_name` | `var.db_password_ssm_parameter_name` → nome do parâmetro SSM no `user_data.sh` |

> As dependências são entre **recursos específicos** (não entre módulos inteiros). Recursos independentes dentro do mesmo módulo ou entre módulos diferentes podem ser provisionados em paralelo pelo Terraform.

---

### Origens Externas do Bootstrap

| Origem externa | Uso no bootstrap |
|---|---|
| Repositórios `dnf` do Amazon Linux 2023 | `dnf install -y docker` |
| GitHub Releases (`docker/compose`) | Plugin Docker Compose v2 + verificação SHA-256 |
| Docker Hub (`php:8.1-apache`) | Imagem base para `docker build` da imagem Moodle |
| `download.moodle.org` | `moodle-latest-401.tgz` (dentro do Dockerfile) |
| `truststore.pki.rds.amazonaws.com` | Bundle de CA do RDS para TLS `verify-full` |
| SSM Parameter Store (AWS) | Leitura das senhas do banco e do administrador em runtime |

---

### Restrições do AWS Learner Lab

| Restrição | Impacto | Solução adotada |
|---|---|---|
| Sem criação de IAM roles/users | Impossível criar `aws_iam_role` ou `aws_iam_instance_profile` | `data "aws_iam_instance_profile" "lab_role"` |
| Sem Route 53 / ACM / CloudFront | Impossível usar domínio próprio ou HTTPS gerenciado | HTTP porta 80 + DNS público automático da EC2 via IMDSv2 |
| Credenciais temporárias (~4h, prefixo `ASIA`) | Expiram durante operações longas | Rotação antes de `terraform apply` longo |
| Terraform ≥ 1.11.0 | Exige suporte a `value_wo` e `ephemeral` | Declarado em `versions.tf` com `required_version` |
| Provider AWS `~> 5.0` | Exige provider recente | Declarado em `versions.tf` |
| Região: `us-east-1` | Padrão do Learner Lab | Configurado em `versions.tf` e `variables.tf` |
