#!/usr/bin/env bash
set -euo pipefail

# Nginx reverse proxy + (optionnel) HTTPS Let's Encrypt pour Bot Panel
# Objectif: fonctionner partout (sans chemins hardcodés), et supporter Socket.IO.
#
# Exemples:
#   sudo ./nginx_setup.sh --domain panel.mondomaine.com --email admin@mondomaine.com
#   sudo ./nginx_setup.sh --domain panel.mondomaine.com --no-ssl
#   sudo PANEL_APP_DIR=/opt/bot-panel/app ./nginx_setup.sh --domain panel.mondomaine.com --email admin@mondomaine.com

RED="\033[0;31m"
GREEN="\033[0;32m"
YELLOW="\033[1;33m"
BLUE="\033[0;34m"
NC="\033[0m"

die() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }
info() { echo -e "${BLUE}[INFO]${NC} $*"; }
ok() { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  die "Ce script doit être exécuté en root (sudo)."
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PANEL_APP_DIR="${PANEL_APP_DIR:-${BOT_PANEL_HOME:-$SCRIPT_DIR}}"
ENV_FILE="${PANEL_APP_DIR}/.env"

DOMAIN=""
EMAIL=""
NO_SSL=0
PANEL_PORT="${PANEL_PORT:-}"

usage() {
  cat <<EOF
Usage: sudo $0 --domain <domaine> [--email <email>] [--no-ssl] [--port <port>] [--app-dir <dir>]

Options:
  --domain     Nom de domaine (ex: panel.mondomaine.com) (obligatoire)
  --email      Email pour Let's Encrypt (recommandé si SSL)
  --no-ssl     Configure uniquement HTTP (pas de certbot)
  --port       Port local du panel (par défaut: lit PANEL_PORT dans .env, sinon 2356)
  --app-dir    Dossier de l'app (par défaut: dossier du script, ou BOT_PANEL_HOME)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) DOMAIN="${2:-}"; shift 2 ;;
    --email) EMAIL="${2:-}"; shift 2 ;;
    --no-ssl) NO_SSL=1; shift ;;
    --port) PANEL_PORT="${2:-}"; shift 2 ;;
    --app-dir) PANEL_APP_DIR="${2:-}"; ENV_FILE="${PANEL_APP_DIR}/.env"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Option inconnue: $1" ;;
  esac
done

[[ -n "$DOMAIN" ]] || { usage; die "Tu dois fournir --domain"; }

if [[ -z "$PANEL_PORT" && -f "$ENV_FILE" ]]; then
  PANEL_PORT="$(grep -E '^PANEL_PORT=' "$ENV_FILE" | head -n 1 | cut -d= -f2 | tr -d '\r' || true)"
fi
PANEL_PORT="${PANEL_PORT:-2356}"

info "Dossier app détecté : ${PANEL_APP_DIR}"
info "Port panel détecté  : ${PANEL_PORT}"
info "Domaine             : ${DOMAIN}"

if [[ ! -d "$PANEL_APP_DIR" ]]; then
  die "Dossier app introuvable: $PANEL_APP_DIR"
fi

info "Installation Nginx (+ certbot si SSL)..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y >/dev/null
apt-get install -y --no-install-recommends nginx curl >/dev/null
if [[ "$NO_SSL" -eq 0 ]]; then
  apt-get install -y --no-install-recommends certbot python3-certbot-nginx >/dev/null
fi
ok "Paquets installés."

# Sanity check: est-ce que le panel répond en local ?
if curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:${PANEL_PORT}/" | grep -qE "200|302|301"; then
  ok "Le panel répond en local sur http://127.0.0.1:${PANEL_PORT}/"
else
  warn "Le panel ne répond PAS en local sur http://127.0.0.1:${PANEL_PORT}/"
  warn "Vérifie d'abord: systemctl status bot-panel ; journalctl -u bot-panel -n 200 --no-pager"
fi

NGX_AVAIL="/etc/nginx/sites-available/bot-panel.conf"
NGX_ENABLED="/etc/nginx/sites-enabled/bot-panel.conf"

cat >"$NGX_AVAIL" <<EOF
# Bot Panel (Flask + Socket.IO) - reverse proxy

map \$http_upgrade \$connection_upgrade {
  default upgrade;
  ""      close;
}

server {
  listen 80;
  listen [::]:80;
  server_name ${DOMAIN};

  client_max_body_size 100m;

  location /socket.io/ {
    proxy_http_version 1.1;
    proxy_set_header Upgrade \$http_upgrade;
    proxy_set_header Connection \$connection_upgrade;
    proxy_set_header Host \$host;
    proxy_set_header X-Real-IP \$remote_addr;
    proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto \$scheme;
    proxy_read_timeout 86400s;
    proxy_send_timeout 86400s;
    proxy_buffering off;
    proxy_pass http://127.0.0.1:${PANEL_PORT};
  }

  location / {
    proxy_http_version 1.1;
    proxy_set_header Host \$host;
    proxy_set_header X-Real-IP \$remote_addr;
    proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto \$scheme;
    proxy_read_timeout 300s;
    proxy_send_timeout 300s;
    proxy_buffering off;
    proxy_pass http://127.0.0.1:${PANEL_PORT};
  }
}
EOF

ln -sf "$NGX_AVAIL" "$NGX_ENABLED"
rm -f /etc/nginx/sites-enabled/default 2>/dev/null || true

nginx -t
systemctl reload nginx
ok "Nginx configuré (HTTP)."

if [[ "$NO_SSL" -eq 1 ]]; then
  ok "Fini. Accès: http://${DOMAIN}"
  exit 0
fi

if [[ -z "$EMAIL" ]]; then
  warn "Aucun --email fourni. Certbot peut demander un email (ou refuser selon config)."
fi

info "Tentative d'activation HTTPS Let's Encrypt..."
CERTBOT_ARGS=(--nginx -d "$DOMAIN" --agree-tos --non-interactive --redirect)
if [[ -n "$EMAIL" ]]; then
  CERTBOT_ARGS+=( -m "$EMAIL" )
else
  CERTBOT_ARGS+=( --register-unsafely-without-email )
fi

if certbot "${CERTBOT_ARGS[@]}"; then
  ok "HTTPS activé. Accès: https://${DOMAIN}"
else
  warn "Certbot a échoué (DNS pas prêt, port 80 bloqué, etc.)."
  warn "Tu peux relancer plus tard: sudo certbot --nginx -d ${DOMAIN}"
fi
