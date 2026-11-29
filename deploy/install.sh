#!/bin/bash
# =============================================================================
# JagaAwan VPS Installer
# Mata Kuliah: Teori Komputasi Awan + Administrasi & Manajemen Jaringan
# Jalankan sebagai root: sudo bash install.sh
# =============================================================================

set -e  # Hentikan jika ada error

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
success() { echo -e "${GREEN}[OK]${NC}   $1"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $1"; }
error()   { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

echo ""
echo -e "${BLUE}╔══════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   JagaAwan VPS Auto Installer v1.0  ║${NC}"
echo -e "${BLUE}╚══════════════════════════════════════╝${NC}"
echo ""

# =============================================================================
# KONFIGURASI — EDIT BAGIAN INI SEBELUM MENJALANKAN
# =============================================================================
SUPABASE_URL="https://XXXXXXXX.supabase.co"
SUPABASE_KEY="sb_secret_XXXXXXXXXXXXXXXX"
SUPABASE_TABLE="scans"
VPS_IP="$(hostname -I | awk '{print $1}')"
DOMAIN="jagaawan.local"
INSTALL_DIR="/opt/jagaawan"
GIT_REPO="https://github.com/holiy111/JagaAwan.git"
# =============================================================================

[[ $EUID -ne 0 ]] && error "Jalankan sebagai root: sudo bash install.sh"
[[ "$SUPABASE_URL" == *"XXXXXXXX"* ]] && error "Isi SUPABASE_URL dan SUPABASE_KEY di bagian KONFIGURASI dulu!"

info "VPS IP terdeteksi: $VPS_IP"
info "Domain lokal: $DOMAIN"
sleep 2

# --------------------------------------------------
# LANGKAH 1: Update & Paket Dasar
# --------------------------------------------------
info "Langkah 1/8 — Update sistem & instalasi paket dasar..."
apt-get update -qq
apt-get upgrade -y -qq
apt-get install -y -qq git curl wget python3 python3-pip python3-venv \
    nginx bind9 bind9utils bind9-doc fail2ban ufw cron
success "Semua paket terinstal."

# --------------------------------------------------
# LANGKAH 2: Clone / Update Repo JagaAwan
# --------------------------------------------------
info "Langkah 2/8 — Menyiapkan kode JagaAwan..."
if [ -d "$INSTALL_DIR" ]; then
    warn "Direktori $INSTALL_DIR sudah ada, melakukan git pull..."
    git -C "$INSTALL_DIR" pull
else
    git clone "$GIT_REPO" "$INSTALL_DIR"
fi

cd "$INSTALL_DIR"
python3 -m venv venv
source venv/bin/activate
pip install -q -r requirements.txt gunicorn
deactivate

# Tulis file .env
cat > "$INSTALL_DIR/.env" <<EOF
SUPABASE_URL=${SUPABASE_URL}
SUPABASE_KEY=${SUPABASE_KEY}
JAGAAWAN_SUPABASE_TABLE=${SUPABASE_TABLE}
EOF

mkdir -p /var/log/jagaawan
chmod 755 /var/log/jagaawan
success "JagaAwan siap di $INSTALL_DIR."

# --------------------------------------------------
# LANGKAH 3: Konfigurasi Bind9 (DNS)
# --------------------------------------------------
info "Langkah 3/8 — Konfigurasi Bind9 DNS Server..."

cat > /etc/bind/named.conf.local <<EOF
zone "${DOMAIN}" {
    type master;
    file "/etc/bind/db.${DOMAIN}";
};
EOF

# Buat file zona DNS
cat > "/etc/bind/db.${DOMAIN}" <<EOF
\$TTL 604800
@   IN  SOA ns1.${DOMAIN}. admin.${DOMAIN}. (
            $(date +%Y%m%d01) ; Serial
            604800 ; Refresh
            86400  ; Retry
            2419200; Expire
            604800 ); Minimum TTL

@       IN  NS   ns1.${DOMAIN}.
ns1     IN  A    ${VPS_IP}
@       IN  A    ${VPS_IP}
www     IN  A    ${VPS_IP}
api     IN  A    ${VPS_IP}
dashboard IN A   ${VPS_IP}
toko    IN  A    ${VPS_IP}
EOF

named-checkconf
named-checkzone "${DOMAIN}" "/etc/bind/db.${DOMAIN}"
systemctl enable bind9
systemctl restart bind9
success "Bind9 DNS Server aktif. Domain: $DOMAIN → $VPS_IP"

# --------------------------------------------------
# LANGKAH 4: Gunicorn Systemd Service (JagaAwan API)
# --------------------------------------------------
info "Langkah 4/8 — Membuat service JagaAwan API (Gunicorn)..."

# Service untuk endpoint 'results' (port 8081)
cat > /etc/systemd/system/jagaawan-results.service <<EOF
[Unit]
Description=JagaAwan Results API (Gunicorn)
After=network.target

[Service]
User=www-data
Group=www-data
WorkingDirectory=${INSTALL_DIR}
ExecStart=${INSTALL_DIR}/venv/bin/gunicorn --workers 2 --bind 127.0.0.1:8081 --timeout 60 "api.main:results"
Restart=on-failure
RestartSec=5s
StandardOutput=append:/var/log/jagaawan/results.log
StandardError=append:/var/log/jagaawan/results-err.log

[Install]
WantedBy=multi-user.target
EOF

# Service untuk endpoint 'scan' (port 8082)
cat > /etc/systemd/system/jagaawan-scan.service <<EOF
[Unit]
Description=JagaAwan Scan API (Gunicorn)
After=network.target

[Service]
User=www-data
Group=www-data
WorkingDirectory=${INSTALL_DIR}
ExecStart=${INSTALL_DIR}/venv/bin/gunicorn --workers 1 --bind 127.0.0.1:8082 --timeout 120 "api.main:scan"
Restart=on-failure
RestartSec=5s
StandardOutput=append:/var/log/jagaawan/scan.log
StandardError=append:/var/log/jagaawan/scan-err.log

[Install]
WantedBy=multi-user.target
EOF

chown -R www-data:www-data "$INSTALL_DIR"
systemctl daemon-reload
systemctl enable jagaawan-results jagaawan-scan
systemctl start jagaawan-results jagaawan-scan
success "Service JagaAwan Results (8081) dan Scan (8082) aktif."

# --------------------------------------------------
# LANGKAH 5: Nginx (Reverse Proxy + Static Web)
# --------------------------------------------------
info "Langkah 5/8 — Konfigurasi Nginx Reverse Proxy..."

cat > /etc/nginx/sites-available/jagaawan <<EOF
# JagaAwan — Main Virtual Host
server {
    listen 80;
    server_name ${DOMAIN} ${VPS_IP} www.${DOMAIN};

    root ${INSTALL_DIR};

    # Halaman utama → Dashboard
    location = / {
        return 302 /dashboard/;
    }

    # Dashboard Keamanan JagaAwan
    location /dashboard/ {
        alias ${INSTALL_DIR}/dashboard/;
        index index.html;
        try_files \$uri \$uri/ /dashboard/index.html;
    }

    # Toko Uji UMKM (Batik Kita Jogja)
    location /toko/ {
        alias ${INSTALL_DIR}/toko_uji/;
        index index.html;
        try_files \$uri \$uri/ /toko_uji/index.html;
    }

    # API Endpoint: GET hasil scan terbaru
    location /api/results {
        proxy_pass http://127.0.0.1:8081/;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_read_timeout 60s;
        add_header Access-Control-Allow-Origin "*";
    }

    # API Endpoint: POST trigger scan
    location /api/scan {
        proxy_pass http://127.0.0.1:8082/;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_read_timeout 120s;
        # Hanya bisa diakses dari localhost (keamanan)
        allow 127.0.0.1;
        allow ${VPS_IP};
        deny all;
    }

    # Health check
    location /health {
        return 200 '{"status":"ok","service":"JagaAwan VPS"}';
        add_header Content-Type application/json;
    }

    # Log
    access_log /var/log/nginx/jagaawan_access.log;
    error_log  /var/log/nginx/jagaawan_error.log;
}
EOF

ln -sf /etc/nginx/sites-available/jagaawan /etc/nginx/sites-enabled/
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl enable nginx
systemctl restart nginx
success "Nginx aktif. Dashboard: http://${VPS_IP}/dashboard/"

# --------------------------------------------------
# LANGKAH 6: Fail2ban (Keamanan API)
# --------------------------------------------------
info "Langkah 6/8 — Konfigurasi Fail2ban..."

cat > /etc/fail2ban/jail.d/jagaawan.conf <<EOF
[nginx-jagaawan]
enabled  = true
port     = http,https
filter   = nginx-http-auth
logpath  = /var/log/nginx/jagaawan_access.log
maxretry = 20
findtime = 300
bantime  = 3600
EOF

systemctl enable fail2ban
systemctl restart fail2ban
success "Fail2ban aktif — blokir IP setelah 20 request gagal dalam 5 menit."

# --------------------------------------------------
# LANGKAH 7: Cron Job (Scan Otomatis)
# --------------------------------------------------
info "Langkah 7/8 — Mendaftarkan cron job scan otomatis..."

CRON_CMD="cd ${INSTALL_DIR} && source venv/bin/activate && python -m scanner.scanner >> /var/log/jagaawan/cron-scan.log 2>&1"
(crontab -l 2>/dev/null | grep -v jagaawan; echo "0 */6 * * * ${CRON_CMD}") | crontab -
success "Cron job terdaftar: scan otomatis setiap 6 jam."

# --------------------------------------------------
# LANGKAH 8: Firewall UFW
# --------------------------------------------------
info "Langkah 8/8 — Konfigurasi Firewall (UFW)..."
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow ssh
ufw allow 80/tcp   # HTTP (Nginx)
ufw allow 53/tcp   # DNS (Bind9)
ufw allow 53/udp   # DNS (Bind9)
ufw --force enable
success "Firewall UFW aktif."

# --------------------------------------------------
# JALANKAN SCAN PERTAMA
# --------------------------------------------------
info "Menjalankan scan pertama ke Supabase..."
cd "$INSTALL_DIR"
source venv/bin/activate
python -m scanner.scanner && success "Scan pertama berhasil!" || warn "Scan gagal, cek .env kamu."
deactivate

# --------------------------------------------------
# RINGKASAN
# --------------------------------------------------
echo ""
echo -e "${GREEN}╔══════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║         INSTALASI JAGAAWAN SELESAI!              ║${NC}"
echo -e "${GREEN}╠══════════════════════════════════════════════════╣${NC}"
echo -e "${GREEN}║  Dashboard : http://${VPS_IP}/dashboard/     ${NC}"
echo -e "${GREEN}║  Toko Uji  : http://${VPS_IP}/toko/          ${NC}"
echo -e "${GREEN}║  API Scan  : POST http://${VPS_IP}/api/scan   ${NC}"
echo -e "${GREEN}║  API Hasil : GET  http://${VPS_IP}/api/results${NC}"
echo -e "${GREEN}║  DNS       : ${DOMAIN} → ${VPS_IP}       ${NC}"
echo -e "${GREEN}║  Scan Auto : Setiap 6 jam (cron)              ${NC}"
echo -e "${GREEN}╚══════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "  Cek status: ${YELLOW}systemctl status jagaawan-results jagaawan-scan nginx bind9 fail2ban${NC}"
