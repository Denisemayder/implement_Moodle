#!/bin/bash
# =============================================================================
# user_data.sh — Bootstrap da EC2 (Amazon Linux 2023): Docker + Moodle 4.1 + RDS
#
# Renderizado pelo Terraform com templatefile(): as interpolações do Terraform
# (cifrão seguido de chave) são substituídas, inclusive em comentários. Por
# isso, expansões do bash com chaves precisariam de cifrão duplicado; este
# script usa apenas a forma $VAR, sem chaves.
#
# SEGURANÇA: este arquivo NÃO contém senhas. As senhas do banco e do
# administrador são lidas do SSM Parameter Store (SecureString) no boot,
# com as credenciais temporárias da LabRole (via IMDSv2). Não há set -x e
# nenhum valor secreto é impresso no log.
# =============================================================================
set -euo pipefail
umask 077

LOG_FILE=/var/log/moodle-bootstrap.log
exec > >(tee -a "$LOG_FILE") 2>&1
log() { echo "[moodle-bootstrap] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }

# ----------------------------------------------------------------------------
# Parâmetros (não secretos) injetados pelo Terraform
# ----------------------------------------------------------------------------
APP_DIR=/opt/moodle
REGION="${aws_region}"
DB_HOST="${rds_address}"
DB_PORT="${rds_port}"
DB_NAME="${db_name}"
DB_USER="${db_username}"
DB_PASSWORD_PARAM="${db_password_param}"
ADMIN_PASSWORD_PARAM="${admin_password_param}"
ADMIN_USER="${admin_user}"
ADMIN_EMAIL="${admin_email}"
SITE_FULLNAME="${site_fullname}"
SITE_SHORTNAME="${site_shortname}"
COMPOSE_VERSION="${compose_version}"
IMAGE=moodle-aws:4.1
CA_FILE="$APP_DIR/certs/rds-ca.pem"
INSTALL_ENV="$APP_DIR/install.env"

# Remove o arquivo temporário de instalação (com senhas) em qualquer saída.
trap 'rm -f "$INSTALL_ENV"' EXIT

# ----------------------------------------------------------------------------
# 1. Docker (repositório oficial do Amazon Linux 2023) — exige versão >= 24
# ----------------------------------------------------------------------------
log "Instalando Docker via dnf"
dnf install -y docker
systemctl enable --now docker

DOCKER_VERSION=$(docker version --format '{{.Server.Version}}')
if [ "$(echo "$DOCKER_VERSION" | cut -d. -f1)" -lt 24 ]; then
  log "ERRO: Docker $DOCKER_VERSION < 24"
  exit 1
fi
log "Docker $DOCKER_VERSION"

# ----------------------------------------------------------------------------
# 2. Docker Compose v2 (plugin da CLI) com verificação de checksum SHA-256
#    O AL2023 não empacota o plugin Compose v2 no dnf.
# ----------------------------------------------------------------------------
log "Instalando Docker Compose $COMPOSE_VERSION"
PLUGIN_DIR=/usr/local/lib/docker/cli-plugins
COMPOSE_BIN=docker-compose-linux-x86_64
COMPOSE_URL="https://github.com/docker/compose/releases/download/$COMPOSE_VERSION"
TMP_DIR=$(mktemp -d)
curl -fsSL --retry 5 -o "$TMP_DIR/$COMPOSE_BIN" "$COMPOSE_URL/$COMPOSE_BIN"
curl -fsSL --retry 5 -o "$TMP_DIR/$COMPOSE_BIN.sha256" "$COMPOSE_URL/$COMPOSE_BIN.sha256"
(cd "$TMP_DIR" && sha256sum -c "$COMPOSE_BIN.sha256")
mkdir -p "$PLUGIN_DIR"
install -m 0755 "$TMP_DIR/$COMPOSE_BIN" "$PLUGIN_DIR/docker-compose"
rm -rf "$TMP_DIR"
log "$(docker compose version)"

# ----------------------------------------------------------------------------
# 3. Arquivos da aplicação: Dockerfile do repositório (embutido, compactado)
#    e bundle de CA do RDS para TLS com verificação (verify-full)
# ----------------------------------------------------------------------------
log "Preparando $APP_DIR"
mkdir -p "$APP_DIR/certs"
chmod 0755 "$APP_DIR" "$APP_DIR/certs"
echo "${dockerfile_b64gz}" | base64 -d | gunzip > "$APP_DIR/Dockerfile"
chmod 0644 "$APP_DIR/Dockerfile"

curl -fsSL --retry 5 -o "$CA_FILE" "https://truststore.pki.rds.amazonaws.com/$REGION/$REGION-bundle.pem"
chmod 0644 "$CA_FILE"

# ----------------------------------------------------------------------------
# 4. DNS público da instância via IMDSv2 (define o wwwroot do Moodle)
# ----------------------------------------------------------------------------
IMDS=http://169.254.169.254/latest
TOKEN=$(curl -fsS -X PUT "$IMDS/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
PUBLIC_DNS=$(curl -fsS -H "X-aws-ec2-metadata-token: $TOKEN" "$IMDS/meta-data/public-hostname")
if [ -z "$PUBLIC_DNS" ]; then
  log "ERRO: DNS público não disponível (verifique enable_dns_hostnames e IP público)"
  exit 1
fi
log "wwwroot: http://$PUBLIC_DNS"

# ----------------------------------------------------------------------------
# 5. Imagem Moodle a partir do Dockerfile do projeto (mesmas extensões PHP)
# ----------------------------------------------------------------------------
log "Construindo a imagem $IMAGE"
docker build -t "$IMAGE" "$APP_DIR"

# Compose da nuvem: sem serviço de banco (usa o RDS) e porta 80 no host.
# PGSSLMODE/PGSSLROOTCERT são lidos pela libpq: TLS com verificação de
# certificado e de hostname (o driver pgsql do Moodle não tem opção de SSL).
cat > "$APP_DIR/docker-compose.yml" <<'COMPOSE'
name: moodle
services:
  moodle:
    image: moodle-aws:4.1
    restart: unless-stopped
    ports:
      - "80:80"
    environment:
      PGSSLMODE: verify-full
      PGSSLROOTCERT: /etc/ssl/rds/rds-ca.pem
    volumes:
      - moodle_html:/var/www/html
      - moodle_data:/var/moodledata
      - ./certs/rds-ca.pem:/etc/ssl/rds/rds-ca.pem:ro
# Volumes nomeados criados no passo 7 (docker run) e reutilizados aqui:
# persistem entre reinícios e reboots no volume EBS da instância.
volumes:
  moodle_html:
    name: moodle_html
    external: true
  moodle_data:
    name: moodle_data
    external: true
COMPOSE
chmod 0644 "$APP_DIR/docker-compose.yml"

# ----------------------------------------------------------------------------
# 6. Aguarda o RDS aceitar conexões TCP na porta do PostgreSQL (até ~15 min)
# ----------------------------------------------------------------------------
log "Aguardando $DB_HOST:$DB_PORT"
for i in $(seq 1 90); do
  if timeout 3 bash -c "cat < /dev/null > /dev/tcp/$DB_HOST/$DB_PORT" 2>/dev/null; then
    log "Banco acessível (tentativa $i)"
    break
  fi
  if [ "$i" -eq 90 ]; then
    log "ERRO: banco inacessível após 15 minutos"
    exit 1
  fi
  sleep 10
done

# ----------------------------------------------------------------------------
# 7. Instalação não interativa (somente se ainda não instalado: idempotente)
# ----------------------------------------------------------------------------
moodle_run() {
  docker run --rm \
    -v moodle_html:/var/www/html \
    -v moodle_data:/var/moodledata \
    -v "$CA_FILE:/etc/ssl/rds/rds-ca.pem:ro" \
    "$@"
}

# O install.php grava o config.php ANTES de criar as tabelas. Por isso a
# conclusão é marcada por um arquivo próprio, criado só após o sucesso.
INSTALL_MARKER=/var/moodledata/.moodle-install-complete

if moodle_run "$IMAGE" test -f "$INSTALL_MARKER"; then
  log "Moodle já instalado (marcador presente): instalação ignorada"
elif moodle_run "$IMAGE" test -f /var/www/html/config.php; then
  # config.php sem marcador = instalação anterior interrompida. Não apaga nada
  # automaticamente (o banco pode estar parcialmente criado): exige análise.
  log "ERRO: config.php existe, mas a instalação não foi concluída. Verifique este log e o banco antes de reinstalar."
  exit 1
else
  log "Lendo senhas do SSM Parameter Store (os valores não são exibidos)"
  if ! DB_PASSWORD=$(aws ssm get-parameter --region "$REGION" --name "$DB_PASSWORD_PARAM" \
      --with-decryption --query Parameter.Value --output text); then
    log "ERRO: falha ao ler $DB_PASSWORD_PARAM (verifique ssm:GetParameter/kms:Decrypt na LabRole)"
    exit 1
  fi
  if ! ADMIN_PASSWORD=$(aws ssm get-parameter --region "$REGION" --name "$ADMIN_PASSWORD_PARAM" \
      --with-decryption --query Parameter.Value --output text); then
    log "ERRO: falha ao ler $ADMIN_PASSWORD_PARAM (verifique ssm:GetParameter/kms:Decrypt na LabRole)"
    exit 1
  fi

  # Arquivo de ambiente 0600, lido literalmente pelo docker run --env-file
  # (sem interpolação). printf é builtin: os valores não aparecem em ps.
  install -m 0600 /dev/null "$INSTALL_ENV"
  printf '%s\n' \
    "MOODLE_DB_PASSWORD=$DB_PASSWORD" \
    "MOODLE_ADMIN_PASSWORD=$ADMIN_PASSWORD" \
    "PUBLIC_DNS=$PUBLIC_DNS" "DB_HOST=$DB_HOST" "DB_PORT=$DB_PORT" \
    "DB_NAME=$DB_NAME" "DB_USER=$DB_USER" "ADMIN_USER=$ADMIN_USER" \
    "ADMIN_EMAIL=$ADMIN_EMAIL" "SITE_FULLNAME=$SITE_FULLNAME" \
    "SITE_SHORTNAME=$SITE_SHORTNAME" \
    "PGSSLMODE=verify-full" "PGSSLROOTCERT=/etc/ssl/rds/rds-ca.pem" \
    > "$INSTALL_ENV"
  unset DB_PASSWORD ADMIN_PASSWORD

  log "Executando admin/cli/install.php (pode levar alguns minutos)"
  # Aspas simples: as variáveis são expandidas DENTRO do contêiner, então o
  # comando registrado pelo Docker contém apenas os nomes, não os valores.
  moodle_run --user www-data --env-file "$INSTALL_ENV" "$IMAGE" sh -c '
    php /var/www/html/admin/cli/install.php \
      --non-interactive --agree-license --lang=en \
      --wwwroot="http://$PUBLIC_DNS" --dataroot=/var/moodledata \
      --dbtype=pgsql --dbhost="$DB_HOST" --dbport="$DB_PORT" \
      --dbname="$DB_NAME" --dbuser="$DB_USER" --dbpass="$MOODLE_DB_PASSWORD" \
      --prefix=mdl_ --fullname="$SITE_FULLNAME" --shortname="$SITE_SHORTNAME" \
      --adminuser="$ADMIN_USER" --adminpass="$MOODLE_ADMIN_PASSWORD" \
      --adminemail="$ADMIN_EMAIL"'
  rm -f "$INSTALL_ENV"

  # config.php guarda a senha do banco (exigência do Moodle): leitura só pelo Apache.
  moodle_run "$IMAGE" sh -c 'chown www-data:www-data /var/www/html/config.php && chmod 0640 /var/www/html/config.php'
  # Só chega aqui se o install.php terminou com código 0 (set -e).
  moodle_run "$IMAGE" touch "$INSTALL_MARKER"
  log "Instalação concluída"
fi

# ----------------------------------------------------------------------------
# 8. Sobe o Moodle (reinicia com o Docker após reboot: restart unless-stopped)
# ----------------------------------------------------------------------------
cd "$APP_DIR"
docker compose up -d

log "Verificando HTTP local"
CODE=000
for i in $(seq 1 30); do
  CODE=$(curl -s -o /dev/null -w '%%{http_code}' http://localhost/login/index.php || true)
  if [ "$CODE" = "200" ]; then
    log "Moodle respondendo HTTP 200 em http://$PUBLIC_DNS"
    exit 0
  fi
  sleep 10
done
# Falha definitiva: código de saída diferente de zero, registrado pelo
# cloud-init (visível em /var/log/cloud-init-output.log e cloud-init status).
log "ERRO: Moodle não respondeu HTTP 200 em 5 minutos (último código: $CODE)"
exit 1

# TODO: (melhoria futura) agendar o cron do Moodle (admin/cli/cron.php a cada
#       minuto, via systemd timer) para tarefas agendadas como e-mails e limpeza.
