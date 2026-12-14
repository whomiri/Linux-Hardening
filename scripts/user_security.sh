#!/bin/bash
set -euo pipefail

LOGIN_DEFS="/etc/login.defs"
GUEST_CONF="/etc/lightdm/lightdm.conf"
DRY_RUN=false

usage() {
    echo "Kullanım: $0 [--dry-run]"
    echo "  --dry-run   Değişiklik uygulamadan yapılacak işlemleri gösterir."
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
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

run_cmd() {
    if [[ "$DRY_RUN" == true ]]; then
        echo "[DRY-RUN] $*"
    else
        "$@"
    fi
}

set_login_def() {
    local key="$1"
    local value="$2"
    local file="$3"

    if grep -Eq "^[[:space:]]*#?[[:space:]]*${key}[[:space:]]+" "$file"; then
        sed -i -E "s|^[[:space:]]*#?[[:space:]]*${key}[[:space:]]+.*|${key}   ${value}|" "$file"
    else
        echo "${key}   ${value}" >> "$file"
    fi
}

echo "[*] Kullanıcı ve parola güvenlik politikaları başlatılıyor (Dry-Run: $DRY_RUN)..."

if [[ ! -f "$LOGIN_DEFS" ]]; then
    echo "[!] '$LOGIN_DEFS' dosyası bulunamadı."
    exit 1
fi

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_FILE="${LOGIN_DEFS}.bak.${TIMESTAMP}"
TMP_FILE="$(mktemp)"

cleanup() {
    rm -f "$TMP_FILE"
}
trap cleanup EXIT

cp "$LOGIN_DEFS" "$TMP_FILE"

set_login_def "PASS_MIN_LEN" "12" "$TMP_FILE"
set_login_def "PASS_MAX_DAYS" "90" "$TMP_FILE"
set_login_def "PASS_MIN_DAYS" "7" "$TMP_FILE"
set_login_def "PASS_WARN_AGE" "14" "$TMP_FILE"

if [[ "$DRY_RUN" == true ]]; then
    echo "[DRY-RUN] /etc/login.defs farkları:"
    diff -u "$LOGIN_DEFS" "$TMP_FILE" || true
else
    echo "[*] Yedek alınıyor: $BACKUP_FILE"
    sudo cp "$LOGIN_DEFS" "$BACKUP_FILE"
    sudo cp "$TMP_FILE" "$LOGIN_DEFS"
    echo "[+] /etc/login.defs güncellendi."
fi

echo "[*] Normal kullanıcılar (UID >= 1000 ve < 65534) kontrol ediliyor..."
while IFS=: read -r user _ uid _ _ _ shell; do
    if [[ "$uid" -ge 1000 && "$uid" -lt 65534 ]]; then
        if [[ "$shell" == "/usr/sbin/nologin" || "$shell" == "/bin/false" ]]; then
            echo "[-] '$user' atlandı (etkileşimsiz shell: $shell)."
            continue
        fi

        if [[ "$DRY_RUN" == true ]]; then
            echo "[DRY-RUN] sudo chage -M 90 -m 7 -W 14 -I 30 \"$user\""
            continue
        fi

        if sudo chage -l "$user" 2>/dev/null | grep -qi "Password expired"; then
            echo "[!] '$user' parolası süresi dolmuş durumda, atlandı."
            continue
        fi

        echo "[+] '$user' için parola yaşlanma/inaktivite politikası uygulanıyor..."
        sudo chage -M 90 -m 7 -W 14 -I 30 "$user"
    fi
done < /etc/passwd

# LightDM idempotent
if [[ -f "$GUEST_CONF" ]]; then
    if grep -Eq "^[[:space:]]*allow-guest[[:space:]]*=[[:space:]]*false" "$GUEST_CONF"; then
        echo "[i] LightDM misafir girişi zaten kapalı (allow-guest=false)."
    elif [[ "$DRY_RUN" == true ]]; then
        echo "[DRY-RUN] $GUEST_CONF içine allow-guest=false eklenecek."
    else
        sudo cp "$GUEST_CONF" "${GUEST_CONF}.bak.${TIMESTAMP}"
        if grep -q "^\[SeatDefaults\]" "$GUEST_CONF"; then
            sudo sed -i '/^\[SeatDefaults\]/a allow-guest=false' "$GUEST_CONF"
        else
            printf "\n[SeatDefaults]\nallow-guest=false\n" | sudo tee -a "$GUEST_CONF" >/dev/null
        fi
        echo "[+] LightDM misafir girişi devre dışı bırakıldı."
    fi
else
    echo "[i] LightDM bulunamadı, misafir hesabı adımı atlandı."
fi

echo "[!] Boş parolalı (kilitli olmayan) hesap kontrolü:"
EMPTY_PW_USERS=$(sudo awk -F: '($2 == "") {print $1}' /etc/shadow || true)
if [[ -n "$EMPTY_PW_USERS" ]]; then
    echo "$EMPTY_PW_USERS"
else
    echo "[+] Boş parolalı aktif hesap bulunamadı."
fi

echo "[+] Kullanıcı güvenlik adımları tamamlandı."
