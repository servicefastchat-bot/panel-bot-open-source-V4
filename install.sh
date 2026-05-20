#!/usr/bin/env bash
# Bot Panel - Déploiement & Optimisation In-Place DevOps Premium
# by kiki & Antigravity
# Version: 3.0.0 (Production In-Place Edition)

set -euo pipefail

# Détection dynamique de l'utilisateur actif
readonly PANEL_USER="${SUDO_USER:-$USER}"
readonly PANEL_GROUP=$(id -gn "$PANEL_USER")

# Couleurs Premium
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly PURPLE='\033[0;35m'
readonly CYAN='\033[0;36m'
readonly WHITE='\033[1;37m'
readonly NC='\033[0m' # No Color

# Variables d'installation
INSTALL_MODE="auto"
SKIP_UPDATES=false
SKIP_FIREWALL=false
PANEL_PORT="${PANEL_PORT:-2356}"

# Détection dynamique des répertoires réels (In-Place Execution)
if [[ -d "$(pwd)/app" ]]; then
    readonly PANEL_APP_DIR="$(pwd)/app"
    readonly PANEL_ROOT_DIR="$(pwd)"
elif [[ -f "$(pwd)/run.py" ]]; then
    readonly PANEL_APP_DIR="$(pwd)"
    readonly PANEL_ROOT_DIR="$(dirname "$(pwd)")"
else
    echo -e "${RED}[ERROR] Script lancé depuis un dossier invalide.${NC}"
    echo -e "${YELLOW}Veuillez exécuter le script depuis le dossier racine cloné (/root/panel-bot-open-source-V3 ou équivalent).${NC}"
    exit 1
fi

print_header() {
    clear
    echo -e "${CYAN}"
    cat << 'EOF'
  ____               ____    _    ____  _   _ ____  
 |  _ \ __ _ _   _  | __ )  / \  / ___|| | | |  _ \ 
 | |_) / _` | | | | |  _ \ / _ \ \___ \| |_| | |_) |
 |  _ < (_| | |_| | | |_) / ___ \ ___) |  _  |  _ < 
 |_| \_\__,_|\__, | |____/_/   \_\____/|_| |_|_| \_\
            |___/                                   
EOF
    echo -e "${WHITE}           Discord Bot Management System [In-Place Edition]${NC}"
    echo -e "${PURPLE}                  100% In-Place DevOps Deployment${NC}"
    echo -e "${WHITE}                            Version 3.0.0${NC}"
    echo
}

print_step() {
    echo -e "${BLUE}[STEP]${NC} $1"
}

print_info() {
    echo -e "${WHITE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_banner() {
    echo -e "${PURPLE}================================================================${NC}"
}

# Vérifications
check_root() {
    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        print_error "Ce script doit être exécuté en tant que root (sudo) pour gérer Systemd."
        exit 1
    fi
}

check_os() {
    if [[ ! -f /etc/os-release ]]; then
        print_error "OS non supporté."
        exit 1
    fi
    source /etc/os-release
    case "$ID" in
        ubuntu|debian)
            print_success "OS supporté: $PRETTY_NAME"
            ;;
        *)
            print_warning "OS non testé: $PRETTY_NAME. Poursuite de l'installation..."
            ;;
    esac
}

check_resources() {
    local mem_kb
    mem_kb=$(grep MemTotal /proc/meminfo | awk '{print $2}')
    local mem_gb=$((mem_kb / 1024 / 1024))
    print_info "RAM physique détectée: ${mem_gb}GB"
}

check_port() {
    if netstat -tuln 2>/dev/null | grep -q ":${PANEL_PORT} "; then
        print_error "Port ${PANEL_PORT} déjà utilisé."
        exit 1
    fi
    print_success "Port ${PANEL_PORT} disponible."
}

# Optimisation Linux In-Place
optimize_system() {
    print_step "Optimisation des paramètres Linux..."
    
    # 1. Swap auto si RAM faible (< 2GB) pour éviter OOM crashes
    local swap_total
    swap_total=$(free -m | grep -i swap | awk '{print $2}')
    if [[ "$swap_total" -lt 1024 ]]; then
        print_info "Swap faible ou inexistant. Création d'un swapfile de 2GB..."
        if dd if=/dev/zero of=/swapfile bs=1M count=2048 status=progress 2>/dev/null; then
            chmod 600 /swapfile
            mkswap /swapfile >/dev/null
            swapon /swapfile >/dev/null
            if ! grep -q "/swapfile" /etc/fstab; then
                echo "/swapfile none swap sw 0 0" >> /etc/fstab
            fi
            print_success "Swap de 2GB activé."
        else
            print_warning "Espace disque insuffisant pour le swap."
        fi
    else
        print_success "Swap existant suffisant."
    fi

    # 2. File Descriptors (nofile limits) pour les connexions multiples des bots
    if ! grep -q "$PANEL_USER soft nofile" /etc/security/limits.conf; then
        cat <<EOF >>/etc/security/limits.conf

# Limites optimisées pour le Panel
$PANEL_USER soft nofile 65535
$PANEL_USER hard nofile 65535
root soft nofile 65535
root hard nofile 65535
EOF
    fi

    # 3. Max inotify watches pour PM2
    if ! sysctl fs.inotify.max_user_watches | grep -q "524288"; then
        echo "fs.inotify.max_user_watches=524288" >> /etc/sysctl.conf
        sysctl -p /etc/sysctl.conf >/dev/null 2>&1 || true
    fi
    print_success "Paramètres système et descripteurs réseau optimisés."
}

# Installation des dépendances système Python
install_system_deps() {
    print_step "Installation des paquets système requis..."
    
    export DEBIAN_FRONTEND=noninteractive
    if [[ "$SKIP_UPDATES" != true ]]; then
        print_info "Mise à jour des listes de paquets..."
        apt-get update -qq
    fi
    
    local packages=(
        curl
        wget
        gnupg
        rsync
        sqlite3
        openssl
        ca-certificates
        python3
        python3-venv
        python3-pip
        python3-dev
        build-essential
        git
        software-properties-common
    )
    apt-get install -y --no-install-recommends "${packages[@]}"
    
    # Auto PPA deadsnakes si Python < 3.11 sur anciennes versions OS
    local py_minor
    py_minor=$(python3 -c 'import sys; print(sys.version_info.minor)' 2>/dev/null || echo 0)
    if [[ "$py_minor" -lt 11 ]]; then
        print_warning "Version Python obsolète (Requis >= 3.11). Installation automatique de Python 3.11..."
        add-apt-repository -y ppa:deadsnakes/ppa
        apt-get update -qq
        apt-get install -y python3.11 python3.11-venv python3.11-dev
        update-alternatives --install /usr/bin/python3 python3 /usr/bin/python3.11 1 --force || true
    fi
    print_success "Dépendances système opérationnelles."
}

# Installation Node/PM2 silencieuse (Uniquement pour le pilotage des bots clients en tâche de fond)
install_pm2() {
    print_step "Vérification des outils de gestion des bots clients (PM2)..."
    
    if ! command -v node >/dev/null 2>&1; then
        print_info "Installation de Node.js v20 (requis pour orchestrer les bots)..."
        curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
        apt-get install -y nodejs
    fi
    
    if ! command -v pm2 >/dev/null 2>&1; then
        npm install -g pm2
    fi
    print_success "Orchestrateur PM2 prêt."
}

# Configuration locale des répertoires in-place
setup_files() {
    print_step "Vérification et création des dossiers locaux..."
    
    mkdir -p "$PANEL_APP_DIR/data"
    mkdir -p "$PANEL_APP_DIR/logs"
    mkdir -p "$PANEL_APP_DIR/botdata"
    
    chown -R "$PANEL_USER:$PANEL_GROUP" "$PANEL_APP_DIR"
    chmod 755 "$PANEL_APP_DIR"
    
    print_success "Dossiers de données configurés dans $PANEL_APP_DIR."
}

# Configuration du Venv In-Place (PEP 668 bypass)
setup_python() {
    print_step "Création et configuration de l'environnement virtuel Python..."
    
    if [[ ! -d "$PANEL_APP_DIR/.venv" ]]; then
        print_info "Création du venv isolé dans $PANEL_APP_DIR/.venv..."
        python3 -m venv "$PANEL_APP_DIR/.venv"
    fi
    
    print_info "Installation des paquets requis via pip..."
    "$PANEL_APP_DIR/.venv/bin/python" -m pip install --upgrade pip
    "$PANEL_APP_DIR/.venv/bin/pip" install -r "$PANEL_APP_DIR/requirements.txt"
    
    print_success "Environnement virtuel Python opérationnel."
}

# Configuration du fichier .env
setup_env() {
    print_step "Configuration du fichier d'environnement .env..."
    local env_file="$PANEL_APP_DIR/.env"
    
    if [[ ! -f "$env_file" ]]; then
        print_info "Génération des clés secrètes..."
        local secret_key enc_key admin_password
        secret_key=$(openssl rand -hex 32)
        enc_key=$(openssl rand -hex 32)
        admin_password=$(openssl rand -base64 18 | tr -d '=+/')
        
        cat >"$env_file" <<EOF
# Bot Panel Configuration
BOT_PANEL_HOME=${PANEL_APP_DIR}
PANEL_PORT=${PANEL_PORT}
PANEL_BIND=0.0.0.0
SECRET_KEY=${secret_key}
TOKEN_ENC_KEY=${enc_key}

# Executor Configuration
BOT_EXECUTOR=pm2
BOT_DOCKER_IMAGE=python:3.11-slim

# Admin Configuration
ADMIN_USERNAME=admin
ADMIN_PASSWORD=${admin_password}

# Quota Configuration
CLIENT_BOT_QUOTA=3

# Security
PYTHONUNBUFFERED=1
EOF
        chown "$PANEL_USER:$PANEL_GROUP" "$env_file"
        chmod 600 "$env_file"
        print_success "Fichier .env généré."
        print_banner
        echo -e "${GREEN}🔑 IDENTIFIANTS ADMIN GÉNÉRÉS AUTOMATIQUEMENT:${NC}"
        echo -e "${WHITE}Username: ${CYAN}admin${NC}"
        echo -e "${WHITE}Password: ${YELLOW}${admin_password}${NC}"
        echo -e "${WHITE}URL Locale: ${BLUE}http://localhost:${PANEL_PORT}${NC}"
        print_banner
    else
        print_info "Fichier .env existant conservé."
    fi
}

# Service Systemd In-Place
setup_systemd() {
    print_step "Configuration du service Systemd..."
    
    cat >/etc/systemd/system/bot-panel.service <<EOF
[Unit]
Description=Discord Bot Management Panel
After=network.target

[Service]
Type=simple
User=${PANEL_USER}
WorkingDirectory=${PANEL_APP_DIR}
EnvironmentFile=${PANEL_APP_DIR}/.env
Environment=PYTHONUNBUFFERED=1
ExecStart=${PANEL_APP_DIR}/.venv/bin/python run.py
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable bot-panel
    print_success "Service Systemd configuré avec succès."
}

# Sentinel & Backups In-Place
setup_backups_and_sentinel() {
    print_step "Configuration des sauvegardes SQLite et du Sentinel d'auto-guérison..."
    
    local backup_dir="$PANEL_APP_DIR/backups"
    mkdir -p "$backup_dir"
    
    # 1. SauvegardeSQLite
    local backup_script="$PANEL_APP_DIR/backup_db.sh"
    cat <<EOF >"$backup_script"
#!/usr/bin/env bash
DB_FILE="$PANEL_APP_DIR/data/panel.db"
BACKUP_DIR="$backup_dir"
DATE=\$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="\$BACKUP_DIR/panel_\$DATE.sqlite"

if [ -f "\$DB_FILE" ]; then
    sqlite3 "\$DB_FILE" ".backup '\$BACKUP_FILE'"
    find "\$BACKUP_DIR" -type f -name "panel_*.sqlite" -mtime +7 -delete
fi
EOF
    chmod +x "$backup_script"
    
    # Backup planifié tous les jours à 3h00
    if ! crontab -l 2>/dev/null | grep -q "backup_db.sh"; then
        (crontab -l 2>/dev/null; echo "0 3 * * * $backup_script") | crontab -
    fi

    # 2. Sentinel Auto-guérison
    local sentinel_script="$PANEL_APP_DIR/sentinel.sh"
    cat <<EOF >"$sentinel_script"
#!/usr/bin/env bash
URL="http://127.0.0.1:${PANEL_PORT}/"
SERVICE="bot-panel"

if ! curl -s --head --request GET "\$URL" --timeout 5 | grep -q "200" && ! systemctl is-active --quiet "\$SERVICE"; then
    echo "\$(date): [Sentinel] Service \$SERVICE injoignable. Relancement d'urgence..." >> "$PANEL_APP_DIR/logs/sentinel.log"
    systemctl restart "\$SERVICE"
fi
EOF
    chmod +x "$sentinel_script"
    
    # Sentinel planifié toutes les 3 minutes
    if ! crontab -l 2>/dev/null | grep -q "sentinel.sh"; then
        (crontab -l 2>/dev/null; echo "*/3 * * * * $sentinel_script") | crontab -
    fi
    
    chown -R "$PANEL_USER:$PANEL_GROUP" "$PANEL_APP_DIR"
    print_success "Sentinel (3 min) et sauvegardes (03h00) activés."
}

# Pare-feu
setup_firewall() {
    if [[ "$SKIP_FIREWALL" == true ]]; then
        print_info "Configuration du firewall ignorée."
        return
    fi
    
    print_step "Configuration automatique du pare-feu..."
    if command -v ufw >/dev/null 2>&1; then
        ufw --force enable
        ufw allow ssh
        ufw allow "${PANEL_PORT}/tcp"
        print_success "Pare-feu UFW configuré."
    elif command -v firewall-cmd >/dev/null 2>&1; then
        firewall-cmd --permanent --add-port="${PANEL_PORT}/tcp"
        firewall-cmd --reload
        print_success "Pare-feu firewalld configuré."
    fi
}

# Démarrage
start_service() {
    print_step "Démarrage du service Bot Panel..."
    systemctl restart bot-panel
    
    local retries=0
    while [[ $retries -lt 30 ]]; do
        if systemctl is-active --quiet bot-panel; then
            print_success "Service démarré et actif."
            return
        fi
        sleep 1
        ((retries++))
    done
    
    print_error "Le service n'a pas pu démarrer."
    systemctl status bot-panel
    exit 1
}

# Vérification finale active
verify_installation() {
    print_step "Validation HTTP active du service..."
    
    # 1. Vérification HTTP (health test)
    local retries=0
    local success=false
    while [[ $retries -lt 10 ]]; do
        if curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:${PANEL_PORT}/" | grep -qE "200|302"; then
            success=true
            break
        fi
        sleep 2
        ((retries++))
    done

    if [[ "$success" == true ]]; then
        print_success "✅ SERVICE EN LIGNE ET ACCESSIBLE !"
    else
        print_error "❌ Le service est démarré mais ne répond pas sur http://127.0.0.1:${PANEL_PORT}/"
        systemctl status bot-panel
        exit 1
    fi
}

main() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --port|-p)
                PANEL_PORT="$2"
                shift 2
                ;;
            --skip-updates)
                SKIP_UPDATES=true
                shift
                ;;
            --skip-firewall)
                SKIP_FIREWALL=true
                shift
                ;;
            --silent|-y)
                INSTALL_MODE="auto"
                SKIP_UPDATES=false
                SKIP_FIREWALL=false
                shift
                ;;
            --help|-h)
                cat <<EOF
Bot Panel In-Place Installer

Usage: $0 [OPTIONS]

Options:
  -p, --port PORT         Port du panel (Défaut: 2356)
  -y, --silent            Mode silencieux 100% automatique
  --skip-updates          Passer les mises à jour apt
  --skip-firewall         Passer la configuration du firewall
EOF
                exit 0
                ;;
            *)
                print_error "Option inconnue: $1"
                exit 1
                ;;
        esac
    done
    
    print_header
    print_info "Lancement du déploiement in-place..."
    print_info "Chemin racine détecté : $PANEL_ROOT_DIR"
    print_info "Chemin application    : $PANEL_APP_DIR"
    print_info "Utilisateur système   : $PANEL_USER"
    
    check_root
    check_os
    check_resources
    check_port
    
    install_system_deps
    install_pm2
    setup_files
    optimize_system
    setup_python
    setup_env
    setup_systemd
    setup_backups_and_sentinel
    setup_firewall
    start_service
    verify_installation
    
    print_banner
    echo -e "${GREEN}🎉 REFONTE ET DÉPLOIEMENT IN-PLACE RÉUSSIS !${NC}"
    print_banner
    echo -e "${WHITE}URL d'accès : ${BLUE}http://$(hostname -I | awk '{print $1}'):${PANEL_PORT}${NC}"
    echo -e "${WHITE}Vérifier le statut : ${CYAN}systemctl status bot-panel${NC}"
    echo -e "${WHITE}Voir les logs :      ${CYAN}journalctl -u bot-panel -f${NC}"
    print_banner
}

main "$@"
