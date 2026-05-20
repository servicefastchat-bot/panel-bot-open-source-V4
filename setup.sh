#!/usr/bin/env bash
set -euo pipefail

# Setup automatisé Bot Panel (prod /opt + in-place) + Nginx
#
# Exemples:
#   sudo ./setup.sh install --mode opt --port 2356 --executor docker
#   sudo ./setup.sh install --mode inplace --executor docker
#   sudo ./setup.sh nginx --mode opt --domain panel.mondomaine.com --email admin@mondomaine.com
#
# Commandes:
#   install | nginx | status | logs | restart | uninstall

RED="\033[0;31m"
GREEN="\033[0;32m"
YELLOW="\033[1;33m"
BLUE="\033[0;34m"
NC="\033[0m"

err() { echo -e "${RED}[ERROR]${NC} $*" >&2; }
ok() { echo -e "${GREEN}[OK]${NC} $*"; }
info() { echo -e "${BLUE}[INFO]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
die() { err "$*"; exit 1; }

need_root() {
  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    die "Ce script doit être exécuté en root (sudo)."
  fi
}

detect_os_id() {
  if [[ -f /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    echo "${ID:-unknown}"
    return
  fi
  echo "unknown"
}

apt_install() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y >/dev/null
  apt-get install -y --no-install-recommends "$@" >/dev/null
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$SCRIPT_DIR"

ACTION="${1:-}"
shift || true

# Defaults
MODE="opt"            # opt | inplace
PANEL_PORT="${PANEL_PORT:-2356}"
EXECUTOR="${BOT_EXECUTOR:-docker}"  # docker | pm2

PANEL_USER="botpanel"
PANEL_GROUP="botpanel"
OPT_HOME="/opt/bot-panel"

DOMAIN=""
EMAIL=""
NO_SSL=0

usage() {
  cat <<EOF
Usage: sudo ./setup.sh <commande> [options]

Commandes:
  install        Installe/Met à jour le panel + systemd
  nginx          Configure Nginx (reverse proxy + SSL optionnel)
  status         Statut systemd
  logs           Logs systemd (tail)
  restart        Redémarre le service
  uninstall      Désinstalle le service (et /opt si mode opt)

Options communes:
  --mode opt|inplace         (défaut: opt)
  --port <port>              (défaut: 2356)
  --executor docker|pm2       (défaut: docker)

Options Nginx:
  --domain <domaine>          obligatoire (ex: panel.mondomaine.com)
  --email <email>             recommandé si SSL
  --no-ssl                    ne configure que HTTP

Exemples:
  sudo ./setup.sh install --mode opt --executor docker
  sudo ./setup.sh nginx --mode opt --domain panel.mondomaine.com --email admin@mondomaine.com
EOF
}

parse_common_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --mode) MODE="${2:-}"; shift 2 ;;
      --port) PANEL_PORT="${2:-}"; shift 2 ;;
      --executor) EXECUTOR="${2:-}"; shift 2 ;;
      --domain) DOMAIN="${2:-}"; shift 2 ;;
      --email) EMAIL="${2:-}"; shift 2 ;;
      --no-ssl) NO_SSL=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) die "Option inconnue: $1" ;;
    esac
  done
}

ensure_user_opt() {
  if ! id -u "$PANEL_USER" >/dev/null 2>&1; then
    useradd --system --create-home --home-dir "/home/${PANEL_USER}" --shell /usr/sbin/nologin "$PANEL_USER"
  fi
  groupadd -f "$PANEL_GROUP" >/dev/null 2>&1 || true
  usermod -a -G "$PANEL_GROUP" "$PANEL_USER" >/dev/null 2>&1 || true
}

panel_paths() {
  if [[ "$MODE" == "opt" ]]; then
    PANEL_HOME="$OPT_HOME"
    APP_DIR="$PANEL_HOME/app"
    VENV_DIR="$PANEL_HOME/.venv"
    SERVICE_USER="$PANEL_USER"
    SERVICE_GROUP="$PANEL_GROUP"
  elif [[ "$MODE" == "inplace" ]]; then
    PANEL_HOME="$REPO_ROOT"
    APP_DIR="$REPO_ROOT/app"
    VENV_DIR="$APP_DIR/.venv"
    SERVICE_USER="${SUDO_USER:-root}"
    SERVICE_GROUP="$(id -gn "$SERVICE_USER" 2>/dev/null || echo "$SERVICE_USER")"
  else
    die "--mode invalide: $MODE (attendu: opt|inplace)"
  fi
  ENV_FILE="$APP_DIR/.env"
}

sync_files_opt() {
  mkdir -p "$PANEL_HOME"
  rsync -a --delete \
    --exclude ".git" \
    --exclude "node_modules" \
    --exclude ".venv" \
    "$REPO_ROOT/app/" "$APP_DIR/"
  chown -R "$SERVICE_USER:$SERVICE_GROUP" "$PANEL_HOME"
}

install_docker_if_needed() {
  if [[ "$EXECUTOR" != "docker" ]]; then
    return
  fi
  if command -v docker >/dev/null 2>&1; then
    ok "Docker déjà présent."
  else
    info "Installation Docker (docker.io)..."
    apt_install docker.io docker-compose-plugin
    systemctl enable --now docker >/dev/null 2>&1 || true
  fi
  # Autoriser l'utilisateur du service à parler au daemon docker
  groupadd -f docker >/dev/null 2>&1 || true
  usermod -aG docker "$SERVICE_USER" >/dev/null 2>&1 || true
}

install_pm2_if_needed() {
  if [[ "$EXECUTOR" != "pm2" ]]; then
    return
  fi
  info "Installation Node.js + PM2 (mode pm2)..."
  apt_install curl ca-certificates gnupg
  if ! command -v node >/dev/null 2>&1; then
    curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
    apt_install nodejs
  fi
  if ! command -v pm2 >/dev/null 2>&1; then
    npm install -g pm2
  fi
}

setup_python_venv() {
  info "Installation Python + venv..."
  apt_install python3 python3-venv python3-pip sqlite3 openssl rsync curl ca-certificates
  if [[ ! -d "$VENV_DIR" ]]; then
    info "Création venv: $VENV_DIR"
    sudo -u "$SERVICE_USER" python3 -m venv "$VENV_DIR"
  fi
  sudo -u "$SERVICE_USER" "$VENV_DIR/bin/python" -m pip install --upgrade pip >/dev/null
  sudo -u "$SERVICE_USER" "$VENV_DIR/bin/pip" install -r "$APP_DIR/requirements.txt" >/dev/null
}

write_env_if_missing() {
  if [[ -f "$ENV_FILE" ]]; then
    ok ".env déjà présent: $ENV_FILE (conservé)"
    return
  fi
  local secret enc_key admin_pass
  secret="$(openssl rand -hex 32)"
  enc_key="$(openssl rand -hex 32)"
  admin_pass="$(openssl rand -base64 18 | tr -d '=+/')"

  cat >"$ENV_FILE" <<EOF
BOT_PANEL_HOME=${APP_DIR}
PANEL_PORT=${PANEL_PORT}
PANEL_BIND=0.0.0.0
SECRET_KEY=${secret}
TOKEN_ENC_KEY=${enc_key}

# bots executor: docker (recommandé) ou pm2
BOT_EXECUTOR=${EXECUTOR}
DOCKER_BIN=docker
BOT_DOCKER_IMAGE_PYTHON=python:3.13-slim
BOT_DOCKER_IMAGE_NODE=node:20-slim

CLIENT_BOT_QUOTA=3
ADMIN_USERNAME=admin
ADMIN_PASSWORD=${admin_pass}
EOF
  chown "$SERVICE_USER:$SERVICE_GROUP" "$ENV_FILE" >/dev/null 2>&1 || true
  chmod 600 "$ENV_FILE" >/dev/null 2>&1 || true

  ok "Identifiants admin générés:"
  echo "  username: admin"
  echo "  password: ${admin_pass}"
  warn "Pense à changer le mot de passe ensuite."
}

install_systemd() {
  info "Installation service systemd..."
  cat >/etc/systemd/system/bot-panel.service <<EOF
[Unit]
Description=Bot Panel (Flask + Socket.IO)
After=network.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_GROUP}
WorkingDirectory=${APP_DIR}
EnvironmentFile=${ENV_FILE}
Environment=PATH=/usr/local/bin:/usr/bin:/bin
Environment=HOME=/home/${SERVICE_USER}
Environment=PM2_HOME=/home/${SERVICE_USER}/.pm2
ExecStart=${VENV_DIR}/bin/python -m bot_panel
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now bot-panel >/dev/null
  ok "Service bot-panel démarré."
}

install_cmd() {
  need_root
  parse_common_args "$@"

  local os
  os="$(detect_os_id)"
  case "$os" in
    ubuntu|debian) ;;
    *) warn "OS non testé (${os}). Tentative quand même." ;;
  esac

  # Base tools (needed early, ex: rsync for mode opt)
  apt_install curl ca-certificates gnupg rsync sqlite3 openssl

  panel_paths
  if [[ "$MODE" == "opt" ]]; then
    ensure_user_opt
    sync_files_opt
  else
    # in-place: juste s'assurer que app/ existe
    [[ -d "$APP_DIR" ]] || die "Dossier app introuvable: $APP_DIR"
  fi

  install_docker_if_needed
  install_pm2_if_needed
  setup_python_venv
  write_env_if_missing
  install_systemd

  ok "URL: http://$(hostname -I | awk '{print $1}'):${PANEL_PORT}"
  warn "Si tu utilises un domaine, fais ensuite: ./setup.sh nginx --domain <...>"
}

nginx_cmd() {
  need_root
  parse_common_args "$@"
  panel_paths
  [[ -n "$DOMAIN" ]] || die "--domain est obligatoire"

  local nginx_script="$APP_DIR/nginx_setup.sh"
  [[ -f "$nginx_script" ]] || die "nginx_setup.sh introuvable: $nginx_script"

  info "Lancement setup Nginx..."
  if [[ "$NO_SSL" -eq 1 ]]; then
    bash "$nginx_script" --domain "$DOMAIN" --no-ssl --app-dir "$APP_DIR" --port "$PANEL_PORT"
  else
    if [[ -n "$EMAIL" ]]; then
      bash "$nginx_script" --domain "$DOMAIN" --email "$EMAIL" --app-dir "$APP_DIR" --port "$PANEL_PORT"
    else
      bash "$nginx_script" --domain "$DOMAIN" --app-dir "$APP_DIR" --port "$PANEL_PORT"
    fi
  fi
}

status_cmd() { need_root; systemctl status bot-panel; }
logs_cmd() { need_root; journalctl -u bot-panel -f; }
restart_cmd() { need_root; systemctl restart bot-panel; ok "Redémarré."; }

uninstall_cmd() {
  need_root
  parse_common_args "$@"
  panel_paths
  systemctl disable --now bot-panel >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/bot-panel.service
  systemctl daemon-reload >/dev/null 2>&1 || true
  if [[ "$MODE" == "opt" ]]; then
    warn "Suppression $OPT_HOME (mode opt)"
    rm -rf "$OPT_HOME"
  fi
  ok "Désinstallé."
}

case "$ACTION" in
  install) install_cmd "$@" ;;
  nginx) nginx_cmd "$@" ;;
  status) status_cmd ;;
  logs) logs_cmd ;;
  restart) restart_cmd ;;
  uninstall) uninstall_cmd "$@" ;;
  ""|-h|--help) usage; exit 0 ;;
  *) usage; die "Commande inconnue: $ACTION" ;;
esac
