#!/bin/bash
# =============================================================================
#  ERPNext 16 (BSuiteERP) — Fresh Install Script
#  Target OS  : Ubuntu 22.04 LTS / 24.04 LTS
#  Frappe     : v16  |  ERPNext : v16
#  Prepared by: Meta Cloud Networks Ltd (MCN) — Beyond Cloud
#  Website    : https://www.mcnets.co.uk
# =============================================================================
# USAGE:
#   1. Upload this script to your Ubuntu server
#   2. chmod +x install_erpnext16.sh
#   3. sudo bash install_erpnext16.sh
#
# The script will prompt for:
#   - Site name (e.g. erp.yourdomain.com)
#   - MySQL root password (new — set during install)
#   - ERPNext admin password
# =============================================================================

set -euo pipefail

# ── Colour helpers ────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

info()    { echo -e "${CYAN}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }
banner()  { echo -e "\n${BOLD}${CYAN}══════════════════════════════════════════${NC}"; \
            echo -e "${BOLD}${CYAN}  $*${NC}"; \
            echo -e "${BOLD}${CYAN}══════════════════════════════════════════${NC}\n"; }

# ── Root check ────────────────────────────────────────────────────────────────
[[ $EUID -ne 0 ]] && error "Please run as root: sudo bash $0"

# ── OS check ─────────────────────────────────────────────────────────────────
OS_VER=$(lsb_release -rs 2>/dev/null || echo "0")
[[ "$OS_VER" == "22.04" || "$OS_VER" == "24.04" ]] || \
  warn "Tested on Ubuntu 22.04/24.04. Detected: $OS_VER — proceed with caution."

# ═════════════════════════════════════════════════════════════════════════════
banner "MCN — ERPNext 16 Installer"
# ═════════════════════════════════════════════════════════════════════════════

# ── User input ────────────────────────────────────────────────────────────────
echo -e "${BOLD}Enter configuration details:${NC}\n"

read -rp "  Site name (e.g. erp.example.com)  : " SITE_NAME
[[ -z "$SITE_NAME" ]] && error "Site name cannot be empty."

read -rsp "  MySQL root password (new)          : " MYSQL_ROOT_PASS; echo
[[ -z "$MYSQL_ROOT_PASS" ]] && error "MySQL root password cannot be empty."

read -rsp "  ERPNext admin password             : " ADMIN_PASS; echo
[[ -z "$ADMIN_PASS" ]] && error "Admin password cannot be empty."

FRAPPE_USER="frappe"
BENCH_DIR="/home/${FRAPPE_USER}/frappe-bench"
NODE_VERSION="18"
PYTHON_VERSION="3.11"

echo ""
info "Site        : $SITE_NAME"
info "Bench path  : $BENCH_DIR"
info "Frappe user : $FRAPPE_USER"
echo ""
read -rp "Proceed with installation? [y/N]: " CONFIRM
[[ "${CONFIRM,,}" != "y" ]] && echo "Aborted." && exit 0

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 1 — System Update & Prerequisites"
# ═════════════════════════════════════════════════════════════════════════════

export DEBIAN_FRONTEND=noninteractive

apt-get update -y
apt-get upgrade -y
apt-get install -y \
  git curl wget gnupg2 software-properties-common \
  apt-transport-https ca-certificates lsb-release \
  build-essential python3-dev python3-pip python3-venv \
  libffi-dev libssl-dev libjpeg-dev libpng-dev \
  libmysqlclient-dev pkg-config \
  redis-server supervisor cron \
  xvfb libfontconfig wkhtmltopdf \
  fontconfig libxrender1 libxext6 \
  ufw fail2ban

success "System packages installed."

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 2 — Node.js ${NODE_VERSION} via NodeSource"
# ═════════════════════════════════════════════════════════════════════════════

curl -fsSL https://deb.nodesource.com/setup_${NODE_VERSION}.x | bash -
apt-get install -y nodejs
npm install -g yarn
success "Node $(node -v) and Yarn $(yarn -v) installed."

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 3 — MySQL 8 Setup"
# ═════════════════════════════════════════════════════════════════════════════

apt-get install -y mysql-server

# Secure MySQL and set root password
mysql --user=root <<EOF
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '${MYSQL_ROOT_PASS}';
DELETE FROM mysql.user WHERE User='';
DELETE FROM mysql.user WHERE User='root' AND Host NOT IN ('localhost','127.0.0.1','::1');
DROP DATABASE IF EXISTS test;
DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';
FLUSH PRIVILEGES;
EOF

# MySQL config for ERPNext
cat > /etc/mysql/conf.d/erpnext.cnf <<MYSQLCONF
[mysqld]
character-set-client-handshake = FALSE
character-set-server            = utf8mb4
collation-server                = utf8mb4_unicode_ci

[mysql]
default-character-set           = utf8mb4
MYSQLCONF

systemctl restart mysql
success "MySQL 8 configured for ERPNext (utf8mb4)."

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 4 — Create Frappe System User"
# ═════════════════════════════════════════════════════════════════════════════

if id "$FRAPPE_USER" &>/dev/null; then
  warn "User '$FRAPPE_USER' already exists — skipping creation."
else
  useradd -m -s /bin/bash "$FRAPPE_USER"
  usermod -aG sudo "$FRAPPE_USER"
  # Allow frappe user passwordless sudo for bench commands
  echo "${FRAPPE_USER} ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/frappe
  chmod 440 /etc/sudoers.d/frappe
  success "System user '$FRAPPE_USER' created."
fi

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 5 — Install bench CLI"
# ═════════════════════════════════════════════════════════════════════════════

pip3 install frappe-bench

# Verify
bench --version || error "bench CLI installation failed."
success "bench CLI installed: $(bench --version)"

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 6 — Initialise Frappe Bench (v16)"
# ═════════════════════════════════════════════════════════════════════════════

sudo -u "$FRAPPE_USER" bash -c "
  cd /home/${FRAPPE_USER}
  bench init frappe-bench \
    --frappe-branch version-16 \
    --python python${PYTHON_VERSION} \
    --verbose
"
success "Frappe bench initialised at ${BENCH_DIR}."

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 7 — Get ERPNext App (v16)"
# ═════════════════════════════════════════════════════════════════════════════

sudo -u "$FRAPPE_USER" bash -c "
  cd ${BENCH_DIR}
  bench get-app erpnext --branch version-16
"
success "ERPNext v16 app downloaded."

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 8 — Create New Site: ${SITE_NAME}"
# ═════════════════════════════════════════════════════════════════════════════

sudo -u "$FRAPPE_USER" bash -c "
  cd ${BENCH_DIR}
  bench new-site ${SITE_NAME} \
    --mariadb-root-password '${MYSQL_ROOT_PASS}' \
    --admin-password '${ADMIN_PASS}' \
    --db-type mariadb
" || {
  # Fallback: some setups use MySQL, not MariaDB label
  sudo -u "$FRAPPE_USER" bash -c "
    cd ${BENCH_DIR}
    bench new-site ${SITE_NAME} \
      --mariadb-root-password '${MYSQL_ROOT_PASS}' \
      --admin-password '${ADMIN_PASS}'
  "
}

success "Site '${SITE_NAME}' created."

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 9 — Install ERPNext on Site"
# ═════════════════════════════════════════════════════════════════════════════

sudo -u "$FRAPPE_USER" bash -c "
  cd ${BENCH_DIR}
  bench --site ${SITE_NAME} install-app erpnext
"
success "ERPNext installed on site '${SITE_NAME}'."

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 10 — Production Setup (Nginx + Supervisor)"
# ═════════════════════════════════════════════════════════════════════════════

apt-get install -y nginx

sudo -u "$FRAPPE_USER" bash -c "
  cd ${BENCH_DIR}
  bench set-config -g developer_mode 0
  bench --site ${SITE_NAME} set-config host_name 'https://${SITE_NAME}'
"

bench setup production "$FRAPPE_USER" --yes

# Enable services
systemctl enable nginx supervisor redis-server mysql
systemctl restart nginx supervisor redis-server

success "Production environment configured."

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 11 — Firewall (UFW)"
# ═════════════════════════════════════════════════════════════════════════════

ufw --force enable
ufw allow OpenSSH
ufw allow 'Nginx Full'
ufw allow 8000  # bench serve fallback
ufw status

success "Firewall rules applied."

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 12 — SSL with Certbot (Let's Encrypt)"
# ═════════════════════════════════════════════════════════════════════════════

apt-get install -y certbot python3-certbot-nginx

info "Attempting SSL certificate for ${SITE_NAME}..."
info "(DNS for ${SITE_NAME} must already point to this server's IP)"

certbot --nginx \
  -d "${SITE_NAME}" \
  --non-interactive \
  --agree-tos \
  --email "admin@${SITE_NAME}" \
  --redirect || warn "SSL cert failed — run manually: certbot --nginx -d ${SITE_NAME}"

# ═════════════════════════════════════════════════════════════════════════════
banner "Step 13 — Final Verification"
# ═════════════════════════════════════════════════════════════════════════════

sudo -u "$FRAPPE_USER" bash -c "
  cd ${BENCH_DIR}
  bench doctor
" || warn "bench doctor reported issues — review above output."

sudo -u "$FRAPPE_USER" bash -c "
  cd ${BENCH_DIR}
  bench --site ${SITE_NAME} list-apps
"

# ═════════════════════════════════════════════════════════════════════════════
banner "✅  Installation Complete"
# ═════════════════════════════════════════════════════════════════════════════

echo -e "${GREEN}${BOLD}"
echo "  ERPNext 16 is now installed and running."
echo ""
echo "  Site URL   : https://${SITE_NAME}"
echo "  Username   : Administrator"
echo "  Password   : [the admin password you set above]"
echo ""
echo "  Bench path : ${BENCH_DIR}"
echo "  Frappe user: ${FRAPPE_USER}"
echo ""
echo "  Useful commands (run as ${FRAPPE_USER}):"
echo "    cd ${BENCH_DIR}"
echo "    bench start                   # dev server"
echo "    bench --site ${SITE_NAME} migrate"
echo "    bench --site ${SITE_NAME} backup"
echo "    bench update --reset          # update all apps"
echo ""
echo "  Meta Cloud Networks Ltd — Beyond Cloud"
echo "  https://www.mcnets.co.uk"
echo -e "${NC}"
