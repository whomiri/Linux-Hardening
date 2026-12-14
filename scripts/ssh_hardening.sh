#!/bin/bash
set -euo pipefail

SSH_CONFIG="/etc/ssh/sshd_config"
SSH_PORT="2222"
DRY_RUN=false
DISABLE_PASSWORD_AUTH=false

usage() {
    echo "Kullanım: $0 [--dry-run] [--disable-password] [--port PORT]"
    echo "  --dry-run           Değişiklik uygulamadan nelerin değişeceğini gösterir."
    echo "  --disable-password  PasswordAuthentication ayarını 'no' yapar (SSH key kuruluysa kullan)."
    echo "  --port PORT         SSH portunu ayarlar (varsayılan: 2222)."
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --disable-password)
            DISABLE_PASSWORD_AUTH=true
            shift
            ;;
        --port)
            SSH_PORT="${2:-}"
            if [[ -z "$SSH_PORT" || ! "$SSH_PORT" =~ ^[0-9]+$ || "$SSH_PORT" -lt 1 || "$SSH_PORT" -gt 65535 ]]; then
                echo "[!] Geçersiz port numarası: $SSH_PORT"
                exit 1
            fi
            shift 2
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

echo "[*] SSH sertleştirme süreci başlatılıyor (Port: $SSH_PORT, Dry-Run: $DRY_RUN)..."

if [[ ! -f "$SSH_CONFIG" ]]; then
    echo "[!] SSH yapılandırma dosyası bulunamadı: $SSH_CONFIG"
    exit 1
fi

if ! command -v sshd >/dev/null 2>&1; then
    echo "[!] 'sshd' komutu bulunamadı. OpenSSH sunucu paketini kontrol edin."
    exit 1
fi

set_sshd_option() {
    local key="$1"
    local value="$2"
    local file="$3"

    if grep -Eq "^[[:space:]]*#?[[:space:]]*${key}[[:space:]]+" "$file"; then
        sed -i -E "s|^[[:space:]]*#?[[:space:]]*${key}[[:space:]]+.*|${key} ${value}|" "$file"
    else
        echo "${key} ${value}" >> "$file"
    fi
}

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_FILE="${SSH_CONFIG}.bak.${TIMESTAMP}"
TMP_FILE="$(mktemp)"

cleanup() {
    rm -f "$TMP_FILE"
}
trap cleanup EXIT

cp "$SSH_CONFIG" "$TMP_FILE"

set_sshd_option "Port" "$SSH_PORT" "$TMP_FILE"
set_sshd_option "PermitRootLogin" "no" "$TMP_FILE"
set_sshd_option "MaxAuthTries" "3" "$TMP_FILE"
set_sshd_option "PermitEmptyPasswords" "no" "$TMP_FILE"
set_sshd_option "X11Forwarding" "no" "$TMP_FILE"
set_sshd_option "PubkeyAuthentication" "yes" "$TMP_FILE"

if [[ "$DISABLE_PASSWORD_AUTH" == true ]]; then
    set_sshd_option "PasswordAuthentication" "no" "$TMP_FILE"
fi

echo "[*] SSH yapılandırma söz dizimi (sshd -t) test ediliyor..."
if ! sshd -t -f "$TMP_FILE"; then
    echo "[!] Yapılandırma testinde hata bulundu! Değişiklikler iptal edildi."
    exit 1
fi
echo "[+] Yapılandırma testi başarılı."

if [[ "$DRY_RUN" == true ]]; then
    echo "[*] Dry-run modu aktif: Yapılacak farklar aşağıdadır:"
    diff -u "$SSH_CONFIG" "$TMP_FILE" || true
    exit 0
fi

echo "[*] Yedek alınıyor: $BACKUP_FILE"
sudo cp "$SSH_CONFIG" "$BACKUP_FILE"

echo "[*] Yeni yapılandırma uygulanıyor..."
sudo cp "$TMP_FILE" "$SSH_CONFIG"

if ! sudo sshd -t; then
    echo "[!] Uygulanan yapılandırmada hata oluştu! Yedek geri yükleniyor: $BACKUP_FILE"
    sudo cp "$BACKUP_FILE" "$SSH_CONFIG"
    exit 1
fi

echo "[*] SSH servisi yeniden başlatılıyor..."
if systemctl list-units --type=service --all | grep -qE "sshd\.service"; then
    sudo systemctl restart sshd
elif systemctl list-units --type=service --all | grep -qE "ssh\.service"; then
    sudo systemctl restart ssh
else
    echo "[!] systemd üzerinde ssh/sshd servisi bulunamadı; servisi manuel kontrol edin."
    exit 1
fi

echo "[+] SSH sertleştirme tamamlandı. Port: $SSH_PORT | Root Login: no"
echo "[i] Yedek dosya: $BACKUP_FILE (Erişimi doğrulamadan mevcut SSH oturumunu kapatma!)"
