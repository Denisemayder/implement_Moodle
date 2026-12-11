# Moodle Docker AWS Challenge

Este repositório é um **template educacional** para um desafio que combina containerização com Docker, infraestrutura como código com Terraform e deploy na nuvem AWS usando o ambiente AWS Learn Lab. O template entrega um ambiente Docker local de referência rodando Moodle 4.x com PostgreSQL 15, além do scaffolding de arquivos, documentação, pipelines de CI/CD e scripts de validação. Os módulos Terraform funcionais e o desenho técnico de arquitetura são **entregas obrigatórias do aluno**.

→ **[Leia o desafio completo](CHALLENGE.md)**


## Pré-requisitos

Antes de começar, verifique se você tem as seguintes ferramentas instaladas e configuradas:

| Ferramenta | Versão mínima | Observação |
|---|---|---|
| [Docker Engine](https://docs.docker.com/get-docker/) | 24.x | Inclui o Docker Compose v2 (`docker compose`) |
| [Terraform](https://developer.hashicorp.com/terraform/install) | **1.11+** | Provider AWS `~> 5.0`. A versão 1.11 é exigida pelas variáveis `ephemeral` e pelos argumentos write-only (`password_wo`, `value_wo`) usados para manter as senhas fora do state |
| [AWS CLI](https://aws.amazon.com/cli/) | 2.x | Para configurar as credenciais do Learn Lab |
| [Git](https://git-scm.com/) | 2.x | Para clonar/forkar o template |
| [Python](https://www.python.org/) | 3.8+ | Para rodar os testes (`pytest` + `hypothesis`) |
| Conta AWS Learn Lab | — | Credenciais temporárias obtidas no portal AWS Academy |

> O ambiente **AWS Learn Lab** fornece credenciais temporárias com permissões restritas (sem IAM, Route 53, ACM ou CloudFront). Consulte [`docs/aws-learn-lab-setup.md`](docs/aws-learn-lab-setup.md) para configurá-las.



## Estrutura do Repositório

```
.
├── .github/
│   └── workflows/                       # Pipelines de CI/CD (GitHub Actions)
│       ├── docker-lint.yml              #   - Lint do Dockerfile (hadolint) + compose config
│       ├── health-check.yml             #   - Health check manual (workflow_dispatch)
│       ├── terraform-plan.yml           #   - terraform plan automático na PR (com resumo) e manual
│       └── terraform-validate.yml       #   - fmt-check + validate
├── .kiro/specs/                         # Spec do Kiro (Requirements, Design, Tasks)
├── screenshots/                         # Evidências (screenshots)
├── terraform/                           # Infraestrutura AWS (raiz + módulos networking, compute, database)
├── docker/                              # Ambiente Docker local de referência (funcional)
│   ├── .env.example                     #   - Variáveis de ambiente documentadas
│   ├── Dockerfile                       #   - Imagem Moodle customizada (extensões PHP)
│   └── docker-compose.yml               #   - Orquestra Moodle + PostgreSQL 15
├── docs/                                # Documentação do desafio
│   ├── architecture-design-template.md  #   - Template do desenho técnico (entrega do aluno)
│   ├── architecture.md                  #   - Arquitetura de referência (gabarito)
│   ├── aws-learn-lab-setup.md           #   - Credenciais e limitações do Learn Lab
│   ├── evaluation-rubric.md             #   - Rubrica de avaliação
│   ├── img/                             #   - Imagens usadas na documentação
│   ├── security-practices.md            #   - Boas práticas de segurança
│   ├── terraform-guide.md               #   - Guia dos comandos Terraform
│   └── troubleshooting.md              #   - Problemas comuns e soluções
├── scripts/
│   └── health-check.sh                  # Verificação automatizada do Moodle
├── tests/                               # Testes de propriedade (pytest + Hypothesis)
│   ├── conftest.py                      #   - Fixtures compartilhadas (repo_root)
│   ├── test_architecture_template_sections.py
│   ├── test_compose_no_hardcoded_creds.py
│   ├── test_dockerfile_extensions.py
│   ├── test_docs_exist.py
│   ├── test_gitignore_patterns.py
│   ├── test_health_check.py
│   ├── test_terraform_module_structure.py
│   ├── test_todo_comments.py
│   └── test_workflow_step_comments.py
├── .gitignore                           # Padrões de segurança (secrets, estado, etc.)
├── CHALLENGE.md                         # Objetivos, entregas e critérios do desafio
├── LICENSE                              # Licença do projeto
├── pyproject.toml                       # Configuração do projeto e dependências de teste
└── README.md                            # Este arquivo (ponto de entrada)
```

> **Nota:** o diretório `terraform/` não faz parte do template original; ele foi criado nesta solução com os módulos `networking`, `compute` e `database`. Veja a seção [Infraestrutura AWS com Terraform](#infraestrutura-aws-com-terraform).



## Ambiente Docker Local

O template entrega um stack Docker funcional para você validar o Moodle localmente antes do deploy na AWS.

```bash
# 1. Entre no diretório docker/
cd docker

# 2. Copie o arquivo de exemplo e preencha as senhas
cp .env.example .env
#    Edite .env e substitua os valores de exemplo (POSTGRES_PASSWORD, MOODLE_PASSWORD, etc.)

# 3. Suba os contêineres (Moodle + PostgreSQL)
docker compose up -d

# 4. Acesse o Moodle no navegador
#    → http://localhost:8081
```

> **Porta local 8081:** nesta solução o `docker-compose.yml` mapeia `8081:80`, porque a porta 8080 já era usada por outro projeto na máquina de desenvolvimento. A alteração foi **autorizada pelo professor**. Na AWS o Moodle responde na porta 80.

Comandos úteis para gerenciar o ambiente:

```bash
docker compose ps              # Verifica o status dos contêineres
docker compose logs -f moodle  # Acompanha os logs do Moodle
docker compose down            # Para e remove os contêineres
docker compose down -v         # Para e remove os contêineres E os volumes (apaga os dados)
```

O `docker-compose.yml` mapeia a porta `8081` do host para a porta `80` do contêiner Moodle e garante que o Moodle só inicia após o PostgreSQL estar saudável (`depends_on: condition: service_healthy`). Os dados são persistidos em volumes nomeados (`db_data`, `moodle_data`, `moodle_www`).

### Health Check

Após subir o ambiente (local ou na AWS), valide se o Moodle está respondendo corretamente:

```bash
./scripts/health-check.sh http://localhost:8081
# Para a instância EC2 na AWS, use o DNS público:
# ./scripts/health-check.sh http://ec2-XX-XX-XX-XX.compute-1.amazonaws.com
```

O script realiza **3 verificações** em sequência, com até 3 tentativas (intervalo de 30s):

| Verificação | O que testa |
|---|---|
| (a) | HTTP 200 na URL raiz |
| (b) | HTTP 200 em `/login/index.php` |
| (c) | Presença da string `Moodle` no corpo da resposta |

**Interpretando a saída:**

- **`exit 0`** com `[✓]`: Moodle saudável — as 3 verificações passaram.
- **`exit 1`** com `[✗]` + diagnóstico: falhou após 3 tentativas. O script indica qual verificação específica falhou (`raiz`, `login` ou `conteudo`) e sugere comandos de troubleshooting (`docker compose logs`, `curl`, etc.).



## Infraestrutura AWS com Terraform

A infraestrutura fica em `terraform/` (raiz) e em três módulos em `terraform/modules/`:

| Módulo | Recursos provisionados |
|---|---|
| **`networking`** | VPC `10.0.0.0/16`; **2 subnets públicas** (`10.0.1.0/24` em `us-east-1a` e `10.0.4.0/24` em `us-east-1b`); **2 subnets privadas** (`10.0.2.0/24` em `us-east-1a` e `10.0.3.0/24` em `us-east-1b`); Internet Gateway; route table pública (`0.0.0.0/0 → IGW`) e privada (somente rota local); SG da EC2 (80 público, 22 restrito a um IP `/32`) e SG do RDS (5432 somente a partir do SG da EC2) |
| **`compute`** | EC2 `t3.medium` (Amazon Linux 2023) na subnet pública A, `LabInstanceProfile` lido via **data source** (nenhum recurso IAM é criado), key pair `vockey`, IMDSv2 obrigatório, EBS `gp3` 20 GB criptografado e `user_data.sh` (via `templatefile()`) que instala Docker e Compose v2 e instala o Moodle no boot. Senha do administrador do Moodle no SSM Parameter Store (`SecureString`) |
| **`database`** | `aws_db_subnet_group` (2 subnets privadas, 2 AZs) e RDS PostgreSQL 15 `db.t3.micro`, 20 GB criptografado, `publicly_accessible = false`. Senha do banco no SSM Parameter Store (`SecureString`) |

> **Tipo da EC2:** o enunciado da prova cita `t3.micro`, enquanto o `CHALLENGE.md`, a rubrica e este template especificam `t3.medium`. Foi mantida a `t3.medium`, conforme a rubrica de avaliação. A divergência está registrada em [`docs/architecture-design.md`](docs/architecture-design.md).

As senhas **não** ficam no código, nos arquivos `.tfvars` nem no state: são variáveis `sensitive` e `ephemeral` gravadas no SSM com argumentos write-only. Restrições do AWS Learn Lab: não use `aws_iam_*`, `aws_route53_*`, `aws_acm_*` nem `aws_cloudfront_*`. Veja [`docs/aws-learn-lab-setup.md`](docs/aws-learn-lab-setup.md).

### Como aplicar o Terraform

```bash
# 1. Inicie o Learner Lab e configure as credenciais temporárias (incluindo aws_session_token)
aws sts get-caller-identity          # deve retornar um ARN assumed-role/voclabs/...

# 2. Valores não secretos (o terraform.tfvars é ignorado pelo Git)
cd terraform
cp terraform.tfvars.example terraform.tfvars && chmod 600 terraform.tfvars
#    Edite ssh_allowed_cidr com o seu IP público no formato x.x.x.x/32

# 3. Valores sensíveis somente no ambiente, digitados sem eco
read -rsp "Usuário do RDS: " TF_VAR_db_username; echo; export TF_VAR_db_username
read -rsp "Senha do RDS: " TF_VAR_db_password; echo; export TF_VAR_db_password
read -rsp "Senha do admin do Moodle: " TF_VAR_moodle_admin_password; echo; export TF_VAR_moodle_admin_password

# 4. Inicializar, validar, planejar e aplicar
terraform init -input=false
terraform fmt -check -recursive
terraform validate
terraform plan -input=false
terraform apply -input=false          # cria recursos e gera custo (confirme com "yes")

# 5. Ao final do uso, remover a infraestrutura
terraform destroy -input=false
```

Requisitos das senhas: a do RDS tem 12 a 128 caracteres, sem espaço, `/`, `"` ou `@`; a do administrador tem 12 ou mais caracteres, com maiúscula, minúscula, número e símbolo.

### Como obter a URL pública do Moodle

```bash
terraform output moodle_url          # http://ec2-....compute-1.amazonaws.com
terraform output ec2_public_dns      # somente o DNS público
```

A instalação do Moodle ocorre no primeiro boot da EC2 e leva alguns minutos depois que o RDS fica disponível. O progresso pode ser acompanhado na instância em `/var/log/moodle-bootstrap.log`. Para validar:

```bash
./scripts/health-check.sh "$(terraform -chdir=terraform output -raw moodle_url)"
```

> O DNS público muda se a EC2 for parada e iniciada (por exemplo, ao fim da sessão do Learner Lab), o que invalida o `wwwroot` configurado no Moodle.

Para a sequência completa de comandos e exemplos de saída, consulte o **[Guia do Terraform](docs/terraform-guide.md)**.



## CI/CD

O repositório inclui pipelines de GitHub Actions em `.github/workflows/`:

| Workflow | Gatilho | O que faz |
|---|---|---|
| [`terraform-validate.yml`](.github/workflows/terraform-validate.yml) | `push` / `pull_request` em `main` (alterações em `terraform/**`) | Executa `terraform fmt -check` e `terraform validate` |
| [`docker-lint.yml`](.github/workflows/docker-lint.yml) | `push` / `pull_request` (alterações em `docker/**`) | Executa `hadolint` no `docker/Dockerfile` e `docker compose config` (com `.env` gerado a partir do `.env.example`) |
| [`terraform-plan.yml`](.github/workflows/terraform-plan.yml) | `pull_request` e `workflow_dispatch` | Executa `init`, `validate` e `plan` com as credenciais temporárias do Learner Lab (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`) e as variáveis `TF_VAR_*` vindas de secrets. Na PR, publica um resumo seguro (status, commit, totais, lista de recursos e link da execução) e falha se o plan falhar |
| [`health-check.yml`](.github/workflows/health-check.yml) | `workflow_dispatch` (input `moodle_url`) | Torna `health-check.sh` executável e o roda contra a URL informada |

> Cada step dos workflows contém um comentário explicativo descrevendo o que a etapa faz.



## Documentação

Toda a documentação de apoio está em `docs/`:

| Documento | Descrição |
|---|---|
| [`docs/architecture-design-template.md`](docs/architecture-design-template.md) | Template para você preencher e entregar como `docs/architecture-design.md` (entrega obrigatória) |
| [`docs/architecture.md`](docs/architecture.md) | Arquitetura de referência da solução AWS (gabarito para professores/monitores) |
| [`docs/aws-learn-lab-setup.md`](docs/aws-learn-lab-setup.md) | Como obter credenciais temporárias do AWS Academy e as limitações do Learn Lab |
| [`docs/terraform-guide.md`](docs/terraform-guide.md) | Guia de referência dos comandos Terraform (`init`, `plan`, `apply`, `destroy`) |
| [`docs/troubleshooting.md`](docs/troubleshooting.md) | Problemas comuns (porta 8080, healthcheck do DB, credenciais expiradas, etc.) e soluções |
| [`docs/evaluation-rubric.md`](docs/evaluation-rubric.md) | Rubrica de avaliação com critérios e pontuações |
| [`docs/security-practices.md`](docs/security-practices.md) | Boas práticas de segurança (secrets, least privilege, estado do Terraform) |



## Testes

Os testes validam a estrutura e configuração do repositório usando **pytest** + **[Hypothesis](https://hypothesis.readthedocs.io/)** (property-based testing, 100 iterações por propriedade). Eles inspecionam o sistema de arquivos e **não** requerem infraestrutura AWS.

```bash
# Instale as dependências (se ainda não tiver)
pip install pytest hypothesis pyyaml

# Rode todos os testes a partir da raiz do repositório
pytest tests/ -v
```

Os testes cobrem, entre outros: extensões PHP obrigatórias no Dockerfile, ausência de credenciais literais no `docker-compose.yml`, padrões do `.gitignore`, estrutura dos módulos Terraform, comentários `# TODO:` nos arquivos de configuração, comentários nos steps dos workflows, seções do template de arquitetura e o comportamento do `health-check.sh`.



## Avaliação

A avaliação do desafio segue a rubrica detalhada em [`docs/evaluation-rubric.md`](docs/evaluation-rubric.md), que pontua infraestrutura provisionada, Moodle acessível, segurança, documentação e o desenho técnico de arquitetura.

> **Critério eliminatório:** a ausência do arquivo `docs/architecture-design.md` (gerado por você a partir de [`docs/architecture-design-template.md`](docs/architecture-design-template.md)) resulta em desclassificação automática, independentemente da pontuação nas demais categorias.

## Evidências da prova prática — RA 6325028

| Evidência | Arquivo |
|---|---|
| Moodle local | [Visualizar](screenshots/moodle-local.png) |
| Docker Containers | [Visualizar](screenshots/docker-containers.png) |
| Moodle na porta 8081 | [Visualizar](screenshots/moodle-porta-8081.png) |
| Terraform Plan | [Visualizar](screenshots/terraform-plan.png) |
| Terraform Apply | [Visualizar](screenshots/terraform-apply.png) |
| EC2 e outputs | [Visualizar](screenshots/aws-ec2-outputs.png) |
| Cloud-init | [Visualizar](screenshots/aws-cloud-init.png) |
| Moodle na AWS | [Visualizar](screenshots/moodle-aws.png) |
| GitHub Actions | [Visualizar](screenshots/github-actions-success.png) |
| Kiro Spec | [Visualizar](screenshots/kiro-spec-compute.png) |

### Resultados finais

- Terraform Apply: 23 recursos criados.
- Moodle acessível pelo DNS público da EC2.
- RDS PostgreSQL privado e disponível.
- Terraform Destroy: 23 recursos removidos.
- GitHub Actions: três workflows aprovados.
- Terraform Plan automatizado com comentário no Pull Request.

### Documentação complementar

- [Resultado do Terraform Plan no CI/CD](docs/terraform-plan-ci.md)
- [Investigação de workflows com Kiro](docs/kiro-workflow-investigate.md)
- [Kiro Spec — Requirements](.kiro/specs/compute/requirements.md)
- [Kiro Spec — Design](.kiro/specs/compute/design.md)
- [Kiro Spec — Tasks](.kiro/specs/compute/tasks.md)

### Observação sobre o diagrama

A infraestrutura implementada possui duas subnets públicas
e duas privadas, distribuídas entre duas zonas de disponibilidade.
O diagrama original não representa a segunda subnet pública
(10.0.4.0/24, us-east-1b), que foi adicionada posteriormente
ao módulo Networking e associada à tabela de rotas pública.
