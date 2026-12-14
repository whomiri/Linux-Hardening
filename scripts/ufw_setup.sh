#!/bin/bash
set -euo pipefail

SSH_PORT="2222"
ALLOW_IP=""
ALLOW_X11=false
DRY_RUN=false

usage() {
    echo "Kullanım: $0 [--port PORT] [--allow-ip IP_VEYA_CIDR] [--allow-x11] [--dry-run]"
    echo "  --port PORT          İzin verilecek SSH portu (varsayılan: 2222)."
    echo "  --allow-ip CIDR      Ek erişim izni verilecek IP veya alt ağ (örn: 192.168.1.10 veya 10.0.0.0/24)."
    echo "  --allow-x11          X11 port aralığını (6000:6007) açar."
    echo "  --dry-run            Kuralları uygulamadan önizleme yapar."
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --port)
            SSH_PORT="${2:-}"
            if [[ -z "$SSH_PORT" || ! "$SSH_PORT" =~ ^[0-9]+$ || "$SSH_PORT" -lt 1 || "$SSH_PORT" -gt 65535 ]]; then
                echo "[!] Geçersiz port numarası: $SSH_PORT"
                exit 1
            fi
            shift 2
            ;;
        --allow-ip)
            ALLOW_IP="${2:-}"
            if [[ -z "$ALLOW_IP" ]]; then
                echo "[!] --allow-ip için bir IP veya CIDR değeri girilmelidir."
                exit 1
            fi
            shift 2
            ;;
        --allow-x11)
            ALLOW_X11=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        -h|--help)
            usage
            ;;
        *)
            echo "[!] Bilinmeyen parametre: $1"
            usage
            ;;
    esac
done

if ! command -v ufw >/dev/null 2>&1; then
    echo "[!] 'ufw' bulunamadı. Önce 'sudo apt update && sudo apt install -y ufw' ile kurun."
    exit 1
fi

run_cmd() {
    if [[ "$DRY_RUN" == true ]]; then
        echo "[DRY-RUN] $*"
    else
        "$@"
    fi
}

rule_exists() {
    local pattern="$1"
    sudo ufw status 2>/dev/null | grep -Fq "$pattern"
}

add_rule_if_missing() {
    local check_pattern="$1"
    shift
    if [[ "$DRY_RUN" == true ]]; then
        echo "[DRY-RUN] sudo ufw $*"
        return 0
    fi
    if rule_exists "$check_pattern"; then
        echo "[i] Kural zaten mevcut, atlanıyor: $check_pattern"
    else
        sudo ufw "$@"
    fi
}

echo "[*] UFW yapılandırması başlatılıyor (SSH Port: $SSH_PORT, Dry-Run: $DRY_RUN)..."

if [[ -f /etc/default/ufw ]]; then
    if grep -q '^IPV6=no' /etc/default/ufw; then
        run_cmd sudo sed -i 's/^IPV6=no/IPV6=yes/' /etc/default/ufw
        echo "[+] IPv6 desteği aktif edildi."
    fi
fi

# Varsayılan politikalar
run_cmd sudo ufw default deny incoming
run_cmd sudo ufw default allow outgoing

# SSH erişimini güvence altına al
add_rule_if_missing "${SSH_PORT}/tcp" allow "${SSH_PORT}/tcp"

# İsteğe bağlı özel IP/CIDR izni
if [[ -n "$ALLOW_IP" ]]; then
    add_rule_if_missing "$ALLOW_IP" allow from "$ALLOW_IP"
fi

# İsteğe bağlı X11 aralığı
if [[ "$ALLOW_X11" == true ]]; then
    add_rule_if_missing "6000:6007/tcp" allow 6000:6007/tcp
    add_rule_if_missing "6000:6007/udp" allow 6000:6007/udp
fi

# Dışa dönük SMTP (25/tcp) engeli
add_rule_if_missing "25/tcp" deny out 25/tcp

# UFW aktif değilse etkinleştir
if [[ "$DRY_RUN" == true ]]; then
    echo "[DRY-RUN] sudo ufw --force enable"
else
    if ! sudo ufw status | grep -q "Status: active"; then
        sudo ufw --force enable
    fi
    echo "[+] UFW aktif kurallar:"
    sudo ufw status verbose
fi
