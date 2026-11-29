#!/bin/bash
# =============================================================================
# JagaAwan — Script Demo Presentasi UAS
# Jalankan: bash /opt/jagaawan/deploy/demo.sh
# =============================================================================

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
RED='\033[0;31m'; BOLD='\033[1m'; NC='\033[0m'

VPS_IP="$(hostname -I | awk '{print $1}')"

banner() {
    echo ""
    echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BOLD}  $1${NC}"
    echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

step() { echo -e "\n${YELLOW}▶ $1${NC}"; sleep 1; }
ok()   { echo -e "  ${GREEN}✓ $1${NC}"; }
info() { echo -e "  ${CYAN}ℹ $1${NC}"; }

clear

echo -e "${CYAN}"
cat << 'EOF'
     ██╗ █████╗  ██████╗  █████╗  █████╗ ██╗    ██╗ █████╗ ███╗  ██╗
     ██║██╔══██╗██╔════╝ ██╔══██╗██╔══██╗██║    ██║██╔══██╗████╗ ██║
     ██║███████║██║  ███╗███████║███████║██║ █╗ ██║███████║██╔██╗██║
██   ██║██╔══██║██║   ██║██╔══██║██╔══██║██║███╗██║██╔══██║██║╚████║
╚█████╔╝██║  ██║╚██████╔╝██║  ██║██║  ██║╚███╔███╔╝██║  ██║██║ ╚███║
 ╚════╝ ╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝ ╚══╝╚══╝ ╚═╝  ╚═╝╚═╝  ╚══╝
EOF
echo -e "${NC}"
echo -e "       ${BOLD}Pemindai Misconfiguration Cloud Storage untuk UMKM${NC}"
echo -e "       ${CYAN}VPS Demo — IP: $VPS_IP${NC}"
echo ""
sleep 2

# ============================================================
banner "LANGKAH 1 — STATUS SEMUA LAYANAN"
# ============================================================
step "Memeriksa status semua layanan..."

for svc in bind9 nginx jagaawan-results jagaawan-scan fail2ban; do
    STATUS=$(systemctl is-active $svc 2>/dev/null)
    if [ "$STATUS" = "active" ]; then
        ok "$svc: RUNNING ✓"
    else
        echo -e "  ${RED}✗ $svc: $STATUS${NC}"
    fi
done

echo ""
info "Port yang terbuka:"
ufw status | grep ALLOW | awk '{print "  " $1 "\t" $2}'

# ============================================================
banner "LANGKAH 2 — DEMO DNS SERVER (Bind9)"
# ============================================================
step "Menjalankan query DNS ke server lokal..."
echo ""
echo -e "  ${BOLD}Query: dig @localhost jagaawan.local${NC}"
dig @localhost jagaawan.local +short 2>/dev/null | while read line; do
    echo -e "  ${GREEN}→ $line${NC}"
done

echo ""
info "Subdomain yang tersedia:"
for sub in www api dashboard toko; do
    result=$(dig @localhost $sub.jagaawan.local +short 2>/dev/null)
    if [ -n "$result" ]; then
        ok "$sub.jagaawan.local → $result"
    fi
done

# ============================================================
banner "LANGKAH 3 — DEMO WEB SERVER (Nginx)"
# ============================================================
step "Test endpoint Nginx..."
echo ""

echo -e "  ${BOLD}GET /health${NC}"
HEALTH=$(curl -s http://localhost/health 2>/dev/null)
echo -e "  ${GREEN}$HEALTH${NC}"

echo ""
echo -e "  ${BOLD}Konfigurasi Virtual Host:${NC}"
grep -E "location|server_name|proxy_pass|alias" /etc/nginx/sites-available/jagaawan 2>/dev/null | \
    grep -v "^#" | head -20 | while read line; do
    echo -e "  ${CYAN}$line${NC}"
done

# ============================================================
banner "LANGKAH 4 — DEMO API HASIL SCAN"
# ============================================================
step "Mengambil hasil scan dari database Supabase..."
echo ""

HASIL=$(curl -s http://localhost/api/results 2>/dev/null)
if [ -n "$HASIL" ]; then
    # Tampilkan dengan format yang rapi
    echo "$HASIL" | python3 -m json.tool 2>/dev/null | head -40
    ok "API berhasil mengembalikan data scan!"
else
    echo -e "  ${RED}✗ API tidak merespons — cek service jagaawan-results${NC}"
fi

# ============================================================
banner "LANGKAH 5 — TRIGGER SCAN BARU"
# ============================================================
step "Memulai scan keamanan baru ke Supabase Storage..."
echo ""

cd /opt/jagaawan 2>/dev/null || { echo "Direktori /opt/jagaawan tidak ditemukan"; exit 1; }
source venv/bin/activate 2>/dev/null

echo -e "  ${BOLD}Menjalankan: python -m scanner.scanner${NC}"
echo ""

python -m scanner.scanner 2>&1 | while read line; do
    echo -e "  ${CYAN}$line${NC}"
done

SCAN_STATUS=$?
deactivate 2>/dev/null

if [ $SCAN_STATUS -eq 0 ]; then
    ok "Scan selesai! Data tersimpan ke Supabase."
else
    echo -e "  ${YELLOW}⚠ Scan selesai dengan peringatan. Cek .env${NC}"
fi

echo ""
step "Mengambil hasil scan terbaru setelah scan baru..."
sleep 2
curl -s http://localhost/api/results | python3 -m json.tool 2>/dev/null | head -20

# ============================================================
banner "LANGKAH 6 — DEMO KEAMANAN"
# ============================================================
step "Menampilkan status keamanan server..."
echo ""

echo -e "  ${BOLD}Firewall UFW:${NC}"
ufw status numbered 2>/dev/null | head -15 | while read line; do
    echo -e "  ${CYAN}$line${NC}"
done

echo ""
echo -e "  ${BOLD}Fail2ban Jails:${NC}"
fail2ban-client status 2>/dev/null | while read line; do
    echo -e "  ${GREEN}$line${NC}"
done

echo ""
echo -e "  ${BOLD}Cron Job (Scan Otomatis):${NC}"
crontab -l 2>/dev/null | grep jagaawan | while read line; do
    echo -e "  ${YELLOW}$line${NC}"
done

# ============================================================
banner "RINGKASAN DEMO"
# ============================================================

echo ""
echo -e "  ${GREEN}${BOLD}URL yang dapat diakses:${NC}"
echo -e "  ${CYAN}Dashboard  : http://$VPS_IP/dashboard/${NC}"
echo -e "  ${CYAN}Toko Uji   : http://$VPS_IP/toko/${NC}"
echo -e "  ${CYAN}API Hasil  : http://$VPS_IP/api/results${NC}"
echo -e "  ${CYAN}Health     : http://$VPS_IP/health${NC}"
echo ""
echo -e "  ${GREEN}${BOLD}Domain (jika DNS laptop sudah diset ke $VPS_IP):${NC}"
echo -e "  ${CYAN}http://jagaawan.local/${NC}"
echo -e "  ${CYAN}http://dashboard.jagaawan.local/${NC}"
echo ""
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  ${BOLD}Demo selesai. Buka browser untuk tampilkan dashboard!${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""
