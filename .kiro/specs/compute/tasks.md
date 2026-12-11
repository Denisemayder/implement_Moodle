# Implementation Plan: Módulo Compute

## Overview

O módulo `compute` está **completamente implementado**. Este plano organiza as
atividades de verificação, validação e testes em cinco grupos, do mais estático
ao mais dinâmico. Nenhuma tarefa cria ou modifica arquivos de código existentes.

As evidências já coletadas estão descritas em cada tarefa para orientar o
operador sobre o que ainda precisa ser executado formalmente.

---

## Tasks

---

### Grupo 1 — Verificação da implementação existente

> Tarefas de leitura e inspeção estática que confirmam que o código está de
> acordo com os requisitos documentados. Nenhum arquivo é modificado.
>
> **Evidência pré-existente:** inspeção estática registrada no `design.md`
> e no `requirements.md` com status ✅ para todos os itens abaixo.

- [ ] 1. Verificar recursos e atributos de segurança em `main.tf`
  - Confirmar que `data "aws_ami" "al2023"` usa `most_recent = true`, filtros
    `al2023-ami-2023.*-x86_64`, `x86_64` e `hvm`, com `owners = ["amazon"]`.
  - Confirmar que `data "aws_iam_instance_profile" "lab_role"` é o único
    mecanismo de acesso ao `LabInstanceProfile` — sem nenhum bloco
    `resource "aws_iam_role"`, `resource "aws_iam_policy"`,
    `resource "aws_iam_role_policy"` ou `resource "aws_iam_instance_profile"`.
  - Confirmar que `aws_ssm_parameter.moodle_admin_password` usa `value_wo`
    (não `value`) e `value_wo_version`.
  - Confirmar que `aws_instance.this` tem:
    - `metadata_options.http_tokens = "required"` (IMDSv2)
    - `metadata_options.http_put_response_hop_limit = 1`
    - `root_block_device.encrypted = true` e `volume_type = "gp3"` e `volume_size = 20`
    - `credit_specification { cpu_credits = "standard" }`
    - `user_data_replace_on_change = true`
  - Confirmar que as duas `lifecycle.precondition` estão presentes: tamanho do
    `user_data` (≤ 21 844 caracteres Base64) e exclusividade de key pair.
  - _Requisitos: 1.1, 2.1, 3.1, 4.1–4.3, 5.1–5.6, 6.1–6.2_

- [ ] 2. Verificar variáveis em `variables.tf`
  - Confirmar que `moodle_admin_password` tem `sensitive = true`,
    `ephemeral = true` e bloco `validation` com as cinco condições AND:
    comprimento 12–128, regex `^[!-~]+$`, presença de maiúscula, minúscula,
    dígito e símbolo.
  - Confirmar que `ec2_public_key` tem `sensitive = true`.
  - Confirmar que `db_username` tem `sensitive = true`.
  - Confirmar regex de `docker_compose_version`: `^v2\.[0-9]+\.[0-9]+$`.
  - Confirmar regex de `moodle_admin_user`: `^[a-z][a-z0-9_.-]{2,49}$`.
  - Confirmar regex de `moodle_admin_email`:
    `^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$`.
  - Confirmar regex de `moodle_site_fullname`: `^[A-Za-z0-9 ._-]{3,80}$`.
  - Confirmar regex de `moodle_site_shortname`: `^[A-Za-z0-9_-]{2,30}$`.
  - _Requisitos: 12.1–12.7_

- [ ] 3. Verificar outputs em `outputs.tf`
  - Confirmar que os seguintes outputs estão declarados: `public_ip`,
    `public_dns`, `ec2_public_ip`, `ec2_public_dns`, `ec2_instance_id`,
    `moodle_url`, `moodle_admin_password_ssm_parameter_name`.
  - Confirmar que `moodle_url` tem valor `"http://${aws_instance.this.public_dns}"`.
  - Confirmar que `moodle_admin_password_ssm_parameter_name` expõe apenas
    `aws_ssm_parameter.moodle_admin_password.name` (nome do parâmetro, não o
    valor da senha).
  - _Requisitos: 7.1–7.3_

- [ ] 4. Verificar `user_data.sh` — estrutura e segurança de credenciais
  - Confirmar presença de `set -euo pipefail` e `umask 077` no início.
  - Confirmar ausência de `set -x` em qualquer linha do arquivo.
  - Confirmar presença de `trap 'rm -f "$INSTALL_ENV"' EXIT`.
  - Confirmar que as interpolações do `templatefile()` inserem apenas **nomes**
    de parâmetros SSM: `${db_password_param}` e `${admin_password_param}` — sem
    nenhuma variável `${db_password}` ou `${admin_password}` com o valor real.
  - Confirmar que o `docker run` para `install.php` usa `--env-file "$INSTALL_ENV"`.
  - Confirmar que o `$INSTALL_ENV` é criado com `install -m 0600`.
  - _Requisitos: 3.2–3.6, 8.3–8.5, 11.1_

- [ ] 5. Verificar `docker/Dockerfile` — extensões PHP e permissões
  - Confirmar imagem base `FROM php:8.1-apache`.
  - Confirmar que `docker-php-ext-install` lista: `mbstring`, `curl`, `zip`,
    `simplexml`, `intl`, `pdo_pgsql`, `pgsql`, `gd`, `opcache`, `sodium`.
  - Confirmar `docker-php-ext-configure gd --with-jpeg` antes do install.
  - Confirmar `a2enmod rewrite`.
  - Confirmar `chmod 0770 /var/moodledata` e `chown -R www-data:www-data`.
  - Confirmar `EXPOSE 80`.
  - _Requisitos: 9.4_

- [ ] 6. Verificar `terraform/main.tf` (raiz) — passagem de outputs entre módulos
  - Confirmar que o módulo `compute` recebe:
    - `public_subnet_id = module.networking.public_subnet_id`
    - `ec2_security_group = module.networking.ec2_security_group_id`
    - `rds_address = module.database.rds_address`
    - `rds_port = module.database.rds_port`
    - `db_name = module.database.db_name`
    - `db_username = module.database.db_username`
    - `db_password_ssm_parameter_name = module.database.db_password_ssm_parameter_name`
  - Confirmar que nenhum bloco `depends_on` explícito é necessário (as
    dependências são implícitas via atributos interpolados).
  - _Requisitos: 13.1–13.4_

---

### Grupo 2 — Validação local do Terraform

> Tarefas de formatação e validação sintática executadas localmente.
>
> **Evidência pré-existente:**
> - `terraform validate` ✅ aprovado (registrado em `requirements.md`).
> - `terraform plan` com **21 recursos** ✅ aprovado com credenciais AWS reais
>   (AMI `ami-0f89c34c58de6af79`, `LabInstanceProfile`, `key_name = "vockey"`).
>
> As tarefas abaixo devem ser executadas formalmente para a configuração atual
> (23 recursos) e documentadas com data e saída.

- [x] 7. Executar `terraform fmt -check -recursive` na raiz `terraform/`
  - Executar o comando a seguir no diretório `terraform/`:
    ```
    terraform fmt -check -recursive
    ```
  - Critério de aceitação: comando encerra com código 0 (sem diferenças de
    formatação). Se retornar código 3, executar `terraform fmt -recursive`
    para corrigir e revisar os arquivos alterados antes de prosseguir.
  - _Requisitos: 1.1 (boa prática de formatação do HCL)_
  - **Evidência (2026-12-08):** `terraform fmt -check -recursive` no diretório `terraform/` — código de saída 0; nenhuma diferença de formatação encontrada. ✅

- [x] 8. Executar `terraform validate` na configuração raiz
  - Executar no diretório `terraform/` (configuração raiz, não apenas o módulo):
    ```
    terraform init -backend=false
    terraform validate
    ```
  - Critério de aceitação: `Success! The configuration is valid.`
  - **Nota:** O `validate` já foi executado com sucesso anteriormente. Esta
    tarefa formaliza a re-execução após qualquer alteração futura.
  - _Requisitos: 1.1–13.6_
  - **Evidência (2026-12-08):** `terraform validate` no diretório `terraform/` — saída: `Success! The configuration is valid.` — código de saída 0. ✅

- [ ] 9. Executar `terraform plan` com 23 recursos (configuração atual)
  - ⚠️ **Requer sessão ativa do AWS Learner Lab** com credenciais válidas
    exportadas no ambiente (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`,
    `AWS_SESSION_TOKEN`).
  - Executar no diretório `terraform/`:
    ```
    terraform plan -input=false -out=tfplan-23recursos.tfplan
    ```
  - Critérios de aceitação:
    - Plano lista **23 recursos** a criar, 0 a alterar, 0 a destruir.
    - AMI AL2023 resolvida sem erros.
    - `LabInstanceProfile` resolvido sem erros.
    - Nenhuma `lifecycle.precondition` acionada.
    - Outputs `public_ip`, `public_dns`, `moodle_url` presentes no plano.
  - **Nota:** O plan com 21 recursos já foi executado com sucesso. Este item
    cobre a configuração atual com a subnet pública B adicionada.
  - _Requisitos: 1.2, 2.2, 5.5, 13.6_

---

### Grupo 3 — Verificação de segurança e dependências

> Verificações focadas nas decisões de segurança implementadas no módulo.
> São inspeções estáticas — não requerem credenciais AWS.

- [ ] 10. Verificar IMDSv2 e hop limit no código Terraform
  - Em `terraform/modules/compute/main.tf`, confirmar que o bloco
    `metadata_options` da `aws_instance.this` contém exatamente:
    ```hcl
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
    ```
  - Registrar resultado: valor esperado encontrado ou desvio identificado.
  - _Requisitos: 5.2, 11.4_

- [ ] 11. Verificar ausência de criação de recursos IAM
  - Buscar em todos os arquivos `.tf` do módulo `compute` por qualquer bloco
    iniciado por `resource "aws_iam_`:
    ```
    grep -rn 'resource "aws_iam_' terraform/modules/compute/
    ```
  - Critério de aceitação: comando retorna sem resultados (código de saída 1).
  - _Requisitos: 2.1_

- [ ] 12. Verificar `value_wo` no parâmetro SSM da senha do admin
  - Em `terraform/modules/compute/main.tf`, confirmar que o recurso
    `aws_ssm_parameter.moodle_admin_password` usa `value_wo` (não `value`).
  - Confirmar ausência de `value =` nesse recurso.
  - _Requisitos: 3.1_

- [ ] 13. Verificar que `user_data.sh` não interpola valores de senha
  - Buscar no template `user_data.sh` por interpolações que possam expor
    senhas diretamente:
    ```
    grep -n '\${db_password}\|\${admin_password}\|DB_PASSWORD=\|ADMIN_PASSWORD=' \
      terraform/modules/compute/user_data.sh
    ```
  - Critério de aceitação: nenhuma ocorrência de interpolação direta de valor
    de senha. Apenas `${db_password_param}` e `${admin_password_param}` (nomes
    de parâmetros SSM) são esperados.
  - _Requisitos: 3.2, 6.5_

- [ ] 14. Verificar dependências implícitas entre módulos
  - Confirmar que `aws_instance.this` referencia
    `aws_ssm_parameter.moodle_admin_password.name` no `local.user_data`
    (criando dependência implícita: EC2 só é criada após o parâmetro SSM).
  - Confirmar que `var.rds_address` é passado como atributo interpolado no
    `user_data` (dependência implícita com o RDS).
  - Confirmar que o Security Group da EC2 vem de `var.ec2_security_group`,
    fornecido pelo módulo `networking` — não criado no módulo `compute`.
  - _Requisitos: 13.1–13.4_

- [ ] 15. Verificar atributos `sensitive` e `ephemeral` nas variáveis de senha
  - Confirmar que `moodle_admin_password` tem:
    - `sensitive   = true`
    - `ephemeral   = true`
  - Confirmar que `ec2_public_key` tem `sensitive = true`.
  - Confirmar que `db_username` tem `sensitive = true`.
  - _Requisitos: 12.7_

- [ ] 16. Verificar `PGSSLMODE=verify-full` e montagem do bundle CA no `user_data.sh`
  - Confirmar que o `docker-compose.yml` gerado pelo `user_data.sh` contém:
    ```yaml
    PGSSLMODE: verify-full
    PGSSLROOTCERT: /etc/ssl/rds/rds-ca.pem
    ```
  - Confirmar que o volume `./certs/rds-ca.pem:/etc/ssl/rds/rds-ca.pem:ro`
    está declarado no serviço Moodle.
  - Confirmar que o bundle CA é baixado de
    `https://truststore.pki.rds.amazonaws.com/$REGION/$REGION-bundle.pem`.
  - _Requisitos: 9.2–9.3_

---

### Grupo 4 — Validação do script user_data.sh e testes de propriedade

> Análise estática do `user_data.sh` e execução dos testes de propriedade
> (PBT com Hypothesis) que validam as regras de aceitação das variáveis do
> módulo. Não requerem credenciais AWS nem executam o script na nuvem.

- [ ] 17. Verificar lógica de idempotência e loops de espera no `user_data.sh`
  - Confirmar presença dos três ramos da lógica de idempotência:
    1. Marcador `/var/moodledata/.moodle-install-complete` presente → pula
       instalação com mensagem de log.
    2. `config.php` presente sem marcador → registra erro e encerra com
       código de saída diferente de zero (sem apagar dados).
    3. Nenhum dos dois → executa instalação completa.
  - Confirmar loop de espera do RDS: 90 iterações × 10 s, timeout de 3 s
    por tentativa via `/dev/tcp/$DB_HOST/$DB_PORT`.
  - Confirmar loop de verificação HTTP: 30 iterações × 10 s,
    `curl -s -o /dev/null -w '%{http_code}'` em
    `http://localhost/login/index.php`.
  - _Requisitos: 10.1–10.6_

- [ ] 18. Verificar comportamento pós-reboot no `user_data.sh` e no Compose
  - Confirmar que o `docker-compose.yml` gerado tem `restart: unless-stopped`
    no serviço Moodle.
  - Confirmar que os volumes `moodle_html` e `moodle_data` são declarados como
    `external: true` com nomes fixos `moodle_html` e `moodle_data`.
  - Registrar que a continuidade do Moodle após reboot depende da política
    `restart: unless-stopped`, não de nova execução do `user_data.sh`.
  - _Requisitos: 9.5, 10.7–10.8_

- [ ] 19. Instalar dependências Python para os testes PBT
  - No diretório raiz do repositório, executar:
    ```
    pip install -e ".[test]"
    ```
  - Critério de aceitação: `pytest`, `hypothesis` e `pyyaml` instalados sem
    erros. Verificar com `pip show hypothesis`.
  - _Pré-requisito para as tarefas 20, 21 e 22._

- [ ] 20. Executar Property 1 — validação completa da senha do administrador
  - Criar (ou verificar que já existe) um arquivo de teste em
    `tests/test_compute_variable_validation.py` com a função
    `test_admin_password_validation` usando `@given(st.text())` com
    `@settings(max_examples=500)`.
  - A função deve reimplementar em Python as cinco condições AND da validação
    HCL de `moodle_admin_password`:
    - Comprimento entre 12 e 128 caracteres.
    - Apenas caracteres `[!-~]` (ASCII imprimível sem espaço).
    - Pelo menos uma letra maiúscula.
    - Pelo menos uma letra minúscula.
    - Pelo menos um dígito.
    - Pelo menos um símbolo (não alfanumérico dentro do charset).
  - Executar:
    ```
    pytest tests/test_compute_variable_validation.py::test_admin_password_validation --tb=short
    ```
  - Critério de aceitação: 500 exemplos passam sem falha.
  - **Property 1 — Validates: Requisitos 12.6, 12.7**
  - _Requisitos: 12.6, 12.7_

- [ ]* 20.1 Registrar resultado do Property 1 no `tasks.md`
  - Anotar data de execução, número de exemplos gerados e resultado (passou /
    falhou). Se falhou, registrar o contraexemplo fornecido pelo Hypothesis.

- [ ] 21. Executar Property 2 — validação do formato da versão do Docker Compose
  - No mesmo arquivo `tests/test_compute_variable_validation.py`, adicionar
    `test_compose_version_validation` usando `@given(st.text())` com
    `@settings(max_examples=500)`.
  - A função deve verificar que a lógica aceita exatamente strings no formato
    `v2.X.Y` (X e Y inteiros não negativos) e rejeita: `v3.0.0`, `2.29.7`
    (sem prefixo `v`), `v2.29` (incompleto), `v2.29.7.1` (quatro partes).
  - Executar:
    ```
    pytest tests/test_compute_variable_validation.py::test_compose_version_validation --tb=short
    ```
  - Critério de aceitação: 500 exemplos passam sem falha.
  - **Property 2 — Validates: Requisito 12.1**
  - _Requisitos: 12.1_

- [ ]* 21.1 Registrar resultado do Property 2 no `tasks.md`
  - Anotar data de execução, número de exemplos gerados e resultado.

- [ ] 22. Executar Property 3 — validação do formato de e-mail do administrador
  - No mesmo arquivo `tests/test_compute_variable_validation.py`, adicionar
    `test_admin_email_validation` usando `@given(st.text())` com
    `@settings(max_examples=500)`.
  - A função deve verificar que a lógica aceita strings que correspondem a
    `^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$` e rejeita: strings sem
    `@`, sem domínio, com TLD de menos de dois caracteres, vazias.
  - Executar:
    ```
    pytest tests/test_compute_variable_validation.py::test_admin_email_validation --tb=short
    ```
  - Critério de aceitação: 500 exemplos passam sem falha.
  - **Property 3 — Validates: Requisito 12.3**
  - _Requisitos: 12.3_

- [ ]* 22.1 Registrar resultado do Property 3 no `tasks.md`
  - Anotar data de execução, número de exemplos gerados e resultado.

- [ ] 23. Executar suite completa de testes existentes
  - Executar no diretório raiz do repositório:
    ```
    pytest tests/ --tb=short -q
    ```
  - A suite inclui os testes já existentes: `test_dockerfile_extensions.py`,
    `test_compose_no_hardcoded_creds.py`, `test_terraform_module_structure.py`,
    entre outros.
  - Critério de aceitação: todos os testes passam sem falha.
  - _Requisitos: 9.4, 2.1 (estrutura dos módulos)_

- [ ] 24. Ponto de verificação — Grupos 1–4
  - Confirmar que todas as tarefas dos Grupos 1 a 4 foram concluídas.
  - Confirmar que os três testes de propriedade (tarefas 20, 21, 22) passaram.
  - Confirmar que `terraform fmt -check`, `terraform validate` e a suite
    `pytest` passaram sem erros.
  - Se qualquer item apresentar desvio, registrar o problema e abrir um item
    de acompanhamento antes de prosseguir para o Grupo 5.

---

### Grupo 5 — Testes pendentes na AWS

> ⚠️ **Requer sessão ativa do AWS Learner Lab e `terraform apply` concluído.**
>
> Todas as tarefas deste grupo dependem de credenciais AWS válidas e de uma
> instância EC2 provisionada. Nenhuma delas pode ser executada localmente.

- [ ] 25. Executar `terraform apply` completo
  - ⚠️ **Requer sessão ativa do AWS Learner Lab.**
  - Exportar credenciais da sessão do Learner Lab e executar:
    ```
    terraform apply -input=false
    ```
  - Critérios de aceitação:
    - 23 recursos criados com sucesso.
    - Outputs `public_ip`, `public_dns` e `moodle_url` com valores reais.
    - Sem erros ou `lifecycle.precondition` acionada.
  - _Requisitos: 1.2, 7.4_

- [ ] 26. Verificar conclusão do bootstrap (cloud-init e log)
  - Via SSH ou SSM Session Manager na instância EC2:
    ```
    cloud-init status --long
    sudo tail -50 /var/log/moodle-bootstrap.log
    ```
  - Critérios de aceitação:
    - `cloud-init status` retorna `status: done`.
    - Log termina com `Moodle respondendo HTTP 200 em http://<DNS_PÚBLICO>`.
    - Sem mensagens `ERRO:` no log.
  - _Requisitos: 8.1–8.5, 9.1, 10.3–10.6_

- [ ] 27. Verificar HTTP 200 na URL do Moodle
  - Executar o script de saúde fornecido no repositório:
    ```
    ./scripts/health-check.sh http://<DNS_PÚBLICO>
    ```
  - Critério de aceitação: script retorna sucesso (HTTP 200 confirmado).
  - _Requisitos: 10.6, 7.4_

- [ ] 28. Verificar Docker ≥ 24 e Docker Compose v2 na instância
  - Via SSH ou SSM Session Manager:
    ```
    docker version --format '{{.Server.Version}}'
    docker compose version
    ```
  - Critérios de aceitação:
    - Versão do Docker ≥ 24.
    - Docker Compose exibe `v2.29.7` (ou a versão configurada em
      `docker_compose_version`).
  - _Requisitos: 8.1–8.5_

- [ ] 29. Verificar marcador de instalação e permissões do `config.php`
  - Via SSH ou SSM Session Manager:
    ```
    # Verificar marcador
    docker exec <container_id> test -f /var/moodledata/.moodle-install-complete && echo OK
    # Verificar permissões do config.php
    docker exec <container_id> stat /var/www/html/config.php
    docker exec <container_id> ls -la /var/www/html/config.php
    ```
  - Critérios de aceitação:
    - Marcador `/var/moodledata/.moodle-install-complete` presente.
    - `config.php` com permissão `0640` e dono `www-data:www-data`.
  - _Requisitos: 10.4–10.5_

- [ ] 30. Verificar ausência de senhas no `terraform.tfstate`
  - Inspecionar o arquivo de estado após o `apply`:
    ```
    grep -i "admin_password\|db_password" terraform.tfstate | grep -v '"name"'
    ```
  - Critério de aceitação: nenhum valor de senha aparece no estado — apenas
    nomes de parâmetros SSM são esperados (garantido por `value_wo`).
  - _Requisitos: 3.1_

- [ ] 31. Verificar IMDSv2 obrigatório na instância
  - Via SSH ou SSM Session Manager, executar sem token:
    ```
    curl -s -o /dev/null -w '%{http_code}' http://169.254.169.254/latest/meta-data/
    ```
  - Critério de aceitação: retorna HTTP 401 (token obrigatório).
  - _Requisitos: 5.2_

- [ ] 32. Verificar que contêineres não acessam o IMDS (hop limit = 1)
  - Dentro do contêiner Moodle via `docker exec`:
    ```
    curl --max-time 5 http://169.254.169.254/latest/meta-data/ 2>&1
    ```
  - Critério de aceitação: comando falha com timeout ou erro de rede (o tráfego
    via bridge Docker é bloqueado pelo `hop_limit = 1`).
  - _Requisitos: 5.2, 11.4_

- [ ] 33. Verificar permissões SSM da LabRole
  - Via SSH ou SSM Session Manager, confirmar que a LabRole permite
    `ssm:GetParameter` com `kms:Decrypt` para os dois parâmetros criados:
    ```
    aws ssm get-parameter --region us-east-1 \
      --name "/<project_name>/moodle/admin_password" \
      --with-decryption --query Parameter.Name --output text
    aws ssm get-parameter --region us-east-1 \
      --name "/<project_name>/db/password" \
      --with-decryption --query Parameter.Name --output text
    ```
  - Critério de aceitação: ambos os comandos retornam o nome do parâmetro
    sem erro de permissão.
  - _Requisitos: 3.3–3.4_

- [ ] 34. Verificar TLS com o RDS (`PGSSLMODE=verify-full`)
  - Via SSH ou SSM Session Manager, dentro do contêiner Moodle:
    ```
    docker exec <container_id> env | grep PGSSL
    ```
  - Confirmar variáveis `PGSSLMODE=verify-full` e
    `PGSSLROOTCERT=/etc/ssl/rds/rds-ca.pem` presentes no ambiente do contêiner.
  - Opcionalmente, verificar nos logs do RDS (ativando `log_connections`) se
    conexões TLS estão sendo estabelecidas.
  - _Requisitos: 9.2–9.3_

- [ ] 35. Verificar idempotência e disponibilidade após reboot
  - Executar reboot da instância EC2 (via console AWS ou `sudo reboot` via SSH).
  - Aguardar reinício do contêiner e verificar:
    ```
    # Moodle responde HTTP 200
    ./scripts/health-check.sh http://<DNS_PÚBLICO>
    # cloud-init NÃO reexecutou o user_data.sh
    sudo grep -c "moodle-bootstrap" /var/log/cloud-init-output.log
    # install.php não aparece após o timestamp do reboot
    sudo grep "install.php" /var/log/moodle-bootstrap.log
    ```
  - Critérios de aceitação:
    - Moodle responde HTTP 200 após reboot sem nova execução do `user_data.sh`.
    - `cloud-init status` continua `done` (não reexecutado).
    - `install.php` não aparece no log após o timestamp do reboot.
  - _Requisitos: 10.7–10.8_

- [ ] 36. Verificar outputs reais após o apply
  - Executar no diretório `terraform/`:
    ```
    terraform output -json
    ```
  - Critérios de aceitação:
    - `public_ip`: endereço IPv4 público válido.
    - `public_dns`: hostname no formato `ec2-X-X-X-X.compute-1.amazonaws.com`
      (ou equivalente na região).
    - `moodle_url`: URL no formato `http://ec2-X-X-X-X.compute-1.amazonaws.com`.
    - `moodle_admin_password_ssm_parameter_name`: nome do parâmetro SSM (sem
      valor de senha).
  - _Requisitos: 7.1–7.4_

---

## Notes

- Tarefas marcadas com `*` são opcionais e podem ser puladas para validação
  mais rápida.
- As evidências pré-existentes (inspeção estática, `terraform validate` e plan
  com 21 recursos) estão documentadas em `requirements.md` e `design.md`.
- O Grupo 5 inteiro requer sessão ativa do AWS Learner Lab (credenciais expiram
  em ~4 horas com prefixo `ASIA`). Renove as credenciais antes de iniciar o
  `terraform apply`.
- Os testes de propriedade (tarefas 20–22) validam a lógica Python equivalente
  às regras HCL — eles não executam o Terraform em si.
- O `terraform.tfstate` é local (`backend = local`). Não versionar nem
  compartilhar o arquivo de estado com credenciais.

---

## Task Dependency Graph

```json
{
  "waves": [
    {
      "id": 0,
      "tasks": ["1", "2", "3", "4", "5", "6"]
    },
    {
      "id": 1,
      "tasks": ["7", "8", "10", "11", "12", "13", "14", "15", "16", "17", "18"]
    },
    {
      "id": 2,
      "tasks": ["19"]
    },
    {
      "id": 3,
      "tasks": ["20", "21", "22", "23"]
    },
    {
      "id": 4,
      "tasks": ["20.1", "21.1", "22.1", "9", "24"]
    },
    {
      "id": 5,
      "tasks": ["25"]
    },
    {
      "id": 6,
      "tasks": ["26", "27", "28", "30", "36"]
    },
    {
      "id": 7,
      "tasks": ["29", "31", "32", "33", "34", "35"]
    }
  ]
}
```
