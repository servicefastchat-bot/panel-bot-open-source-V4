# 🤖 Bot Panel — Panel Discord “style Pterodactyl”

Bot Panel est un panel web (Flask + Socket.IO) pour **créer et gérer des bots Discord** (Python et Node.js) avec une UI type hébergeur : start/stop/restart, logs live, fichiers, variables d’environnement, quotas et limites de ressources.

> Tu as demandé “un nouveau setup automatisé + un nouveau README pour Git” : ce README décrit **le nouveau script `setup.sh`** (prod `/opt` + in-place).  
> Si tu veux ensuite “repenser tout le board / HTML”, on fera ça en étape séparée (c’est un chantier UI/UX plus gros).

---

## ✅ Fonctionnalités (résumé)

- Multi-utilisateurs (admin / user), quotas.
- Gestion des bots : start/stop/restart, logs live, backup zip, fichiers, `.env`.
- Limites ressources : RAM/CPU + garde-fou “disque” (best-effort).
- **Exécuteur bots** :
  - `docker` (recommandé) : 1 conteneur par bot, isolation.
  - `pm2` : process manager (moins isolé).
- Templates : Python (`discord.py`) + Node (`discord.js`).

---

## 📦 Installation (automatique)

### Option A — Production (recommandé) : installation dans `/opt/bot-panel`

```bash
git clone <ton-repo>
cd panel-batV675677-main
chmod +x setup.sh

sudo ./setup.sh install --mode opt --port 2356 --executor docker
```

Ensuite :
- URL : `http://IP_DU_VPS:2356`
- Identifiants admin : affichés par le script + stockés dans `/opt/bot-panel/app/.env`

### Option B — In-place (dev) : tourne dans le dossier cloné

```bash
sudo ./setup.sh install --mode inplace --port 2356 --executor docker
```

---

## 🌐 Nginx + HTTPS (automatique)

Après l’installation, configure le reverse-proxy Nginx (avec Let’s Encrypt si possible) :

```bash
sudo ./setup.sh nginx --mode opt --domain panel.mondomaine.com --email admin@mondomaine.com
```

Sans HTTPS (HTTP uniquement) :
```bash
sudo ./setup.sh nginx --mode opt --domain panel.mondomaine.com --no-ssl
```

---

## ⚙️ Configuration (.env)

Le fichier `.env` est généré automatiquement au premier install :
- Mode prod : `/opt/bot-panel/app/.env`
- Mode in-place : `./app/.env`

Variables importantes :
```env
PANEL_PORT=2356
PANEL_BIND=0.0.0.0

BOT_EXECUTOR=docker
DOCKER_BIN=docker
BOT_DOCKER_IMAGE_PYTHON=python:3.13-slim
BOT_DOCKER_IMAGE_NODE=node:20-slim

TOKEN_ENC_KEY=<hex 32 bytes>
SECRET_KEY=<random>
```

---

## 🧰 Commandes utiles

```bash
sudo ./setup.sh status
sudo ./setup.sh logs
sudo ./setup.sh restart
sudo ./setup.sh uninstall --mode opt
```

---

## 🐳 Notes “Docker façon Pterodactyl”

- 1 conteneur par bot (`bot_<port>`).
- Logs live via `docker logs` (avec rotation).
- En Docker, la “console stdin” n’est pas un vrai stdin comme PM2 : c’est un **`docker exec`** (pratique, mais différent).  
  Si tu veux une console interactive “comme Pterodactyl”, il faudra ajouter un mini agent dans le conteneur (à faire ensuite).

---

## 🧯 Dépannage rapide

### Nginx affiche 502 / page blanche
1) Vérifie que le panel répond localement :
```bash
curl -I http://127.0.0.1:2356/
```
2) Vérifie le service :
```bash
sudo systemctl status bot-panel
sudo journalctl -u bot-panel -n 200 --no-pager
```
3) Vérifie Nginx :
```bash
sudo nginx -t
sudo tail -n 200 /var/log/nginx/error.log
```

---

## 📄 Licence

MIT (voir `LICENSE`).
