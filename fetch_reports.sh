#!/usr/bin/env bash
# ==============================================================================
# fetch_reports.sh - Kéo báo cáo CSV từ AWS Scanner về máy Local & tự động mở
# Cách dùng:
#   bash fetch_reports.sh <SCANNER_PUBLIC_IP>
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCAL_REPORT_DIR="${SCRIPT_DIR}/3-cis-pg-scan/reports"
mkdir -p "$LOCAL_REPORT_DIR"

# 1. Xác định SSH key
SSH_KEY=""
for candidate in \
    "${SCRIPT_DIR}/1-infrastructure/cis_pg_key" \
    "${SCRIPT_DIR}/../cis_pg_key" \
    "${SCRIPT_DIR}/../../cis_pg_key" \
    "${HOME}/.ssh/cis_pg_key"; do
    if [[ -f "$candidate" ]]; then
        SSH_KEY="$candidate"
        break
    fi
done

if [[ -z "$SSH_KEY" ]]; then
    echo "[ERROR] Không tìm thấy khóa SSH cis_pg_key!"
    exit 1
fi

# 2. Xác định Public IP của máy Scanner
SCANNER_IP="${1:-}"
if [[ -z "$SCANNER_IP" ]] && command -v terraform >/dev/null 2>&1 && [[ -d "${SCRIPT_DIR}/1-infrastructure/.terraform" ]]; then
    SCANNER_IP=$(terraform -chdir="${SCRIPT_DIR}/1-infrastructure" output -raw scanner_public_ip 2>/dev/null || true)
fi

if [[ -z "$SCANNER_IP" ]]; then
    read -rp "Nhập Public IP của máy AWS Scanner (vd: 52.207.228.202): " SCANNER_IP
fi

if [[ -z "$SCANNER_IP" ]]; then
    echo "[ERROR] Chưa cung cấp Public IP của máy Scanner!"
    exit 1
fi

echo "[INFO] Đang tải file báo cáo CSV từ ubuntu@${SCANNER_IP}..."

if ! scp -i "$SSH_KEY" -o StrictHostKeyChecking=no \
    "ubuntu@${SCANNER_IP}:~/NT542-Group7-Project/3-cis-pg-scan/reports/*.csv" \
    "${LOCAL_REPORT_DIR}/" 2>/dev/null; then
    scp -i "$SSH_KEY" -o StrictHostKeyChecking=no \
        "ubuntu@${SCANNER_IP}:~/3-cis-pg-scan/reports/*.csv" \
        "${LOCAL_REPORT_DIR}/"
fi

echo "[INFO] Đã tải về thư mục: ${LOCAL_REPORT_DIR}"
ls -lt "${LOCAL_REPORT_DIR}"/*.csv 2>/dev/null || { echo "[WARN] Không có file CSV nào."; exit 0; }

# 3. Tự động mở file CSV mới nhất trên máy Local
LATEST_CSV=$(ls -t "${LOCAL_REPORT_DIR}"/*.csv | head -n 1)
echo "[INFO] Đang mở file mới nhất: $(basename "$LATEST_CSV")"

if command -v cygpath >/dev/null 2>&1; then
    cmd.exe /c start "" "$(cygpath -w "$LATEST_CSV")"
elif command -v wslpath >/dev/null 2>&1; then
    cmd.exe /c start "" "$(wslpath -w "$LATEST_CSV")"
elif [[ "$(uname -s)" == "Darwin" ]]; then
    open "$LATEST_CSV"
elif command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$LATEST_CSV"
else
    echo "[INFO] Vui lòng mở file thủ công tại: ${LATEST_CSV}"
fi
