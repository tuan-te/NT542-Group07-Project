#!/usr/bin/env bash
# ==============================================================================
# Kịch bản điều phối trung tâm (Orchestrator) - CIS PostgreSQL 16 Audit
# Nhóm 7 - NT542.R12
# Cách dùng: bash master_cis_scan.sh [TARGET_IP]
# ==============================================================================

set -o pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${BASE_DIR}/utils/common_functions.sh"

# Nhận IP mục tiêu từ tham số dòng lệnh (mặc định Primary: 10.0.10.50)
export TARGET_IP="${1:-10.0.10.50}"
TIMESTAMP=$(date +"%Y-%m-%d_%H-%M-%S")
export REPORT_CSV="${BASE_DIR}/reports/CIS_PG16_REPORT_${TARGET_IP}_${TIMESTAMP}.csv"

echo -e "${BLUE}========================================================================${NC}"
echo -e "${BOLD}${CYAN}        CIS POSTGRESQL 16 BENCHMARK - AUTOMATED AUDIT FRAMEWORK         ${NC}"
echo -e "${BLUE}========================================================================${NC}"
log_info "Target Host : ${BOLD}${TARGET_IP}${NC}"
log_info "SSH Key     : ${SSH_KEY}"
log_info "Report File : ${REPORT_CSV}"
echo ""

# 1. Kiểm tra kết nối SSH tới máy mục tiêu trước khi quét
log_info "Đang kiểm tra kết nối SSH tới ${TARGET_IP}..."
if ! run_remote_cmd "echo ok" | grep -q "ok"; then
    log_error "Không thể kết nối SSH tới ${SSH_USER}@${TARGET_IP}!"
    log_error "Vui lòng kiểm tra lại IP, Security Group hoặc quyền khóa ${SSH_KEY} (chmod 600)."
    exit 1
fi
log_info "Kết nối SSH thành công! Bắt đầu quá trình kiểm tra...\n"

# 2. Khởi tạo file báo cáo CSV
init_csv "$REPORT_CSV"

# 3. Thực thi tuần tự 4 Module kiểm tra (Fault-tolerant)
MODULES=(
    "check_os_file.sh:Module 1 - OS & File Permissions"
    "check_account_privileges.sh:Module 2 - Tài khoản & Phân quyền SQL"
    "check_network_auth.sh:Module 3 - Mạng, Xác thực & Replication"
    "check_logging_audit.sh:Module 4 - Logging & pgAudit"
)

for entry in "${MODULES[@]}"; do
    script_name="${entry%%:*}"
    module_desc="${entry#*:}"
    script_path="${BASE_DIR}/scripts/${script_name}"

    echo -e "${BLUE}------------------------------------------------------------------------${NC}"
    echo -e "${BOLD}[RUNNING] ${module_desc} (${script_name})${NC}"
    echo -e "${BLUE}------------------------------------------------------------------------${NC}"

    if [[ -f "$script_path" ]]; then
        bash "$script_path"
        if [[ $? -ne 0 ]]; then
            log_warn "Module ${script_name} gặp cảnh báo khi thực thi, tiếp tục các module còn lại..."
        fi
    else
        log_warn "Chưa tìm thấy tệp ${script_path} (Đang chờ thành viên tích hợp)."
    fi
    echo ""
done

# 4. Tổng hợp kết quả và tính Compliance Score từ file CSV
TOTAL=$(awk 'NR>1 {count++} END {print count+0}' "$REPORT_CSV")
PASS_COUNT=$(awk -F'","' 'NR>1 && $5=="PASS" {count++} END {print count+0}' "$REPORT_CSV")
FAIL_COUNT=$(awk -F'","' 'NR>1 && $5=="FAIL" {count++} END {print count+0}' "$REPORT_CSV")
WARN_COUNT=$(awk -F'","' 'NR>1 && $5=="WARN" {count++} END {print count+0}' "$REPORT_CSV")
ERROR_COUNT=$(awk -F'","' 'NR>1 && $5=="ERROR" {count++} END {print count+0}' "$REPORT_CSV")

if [[ "$TOTAL" -gt 0 ]]; then
    SCORE=$(awk "BEGIN {printf \"%.1f\", ($PASS_COUNT / $TOTAL) * 100}")
else
    SCORE="0.0"
fi

echo -e "${BLUE}========================================================================${NC}"
echo -e "${BOLD}                   CIS POSTGRESQL 16 AUDIT - FINAL SUMMARY              ${NC}"
echo -e "${BLUE}========================================================================${NC}"
printf "  %-20s : %s\n" "Date" "$TIMESTAMP"
printf "  %-20s : %s\n" "Target Host" "$TARGET_IP"
printf "  %-20s : %s\n" "Total Checks" "$TOTAL"
printf "  %-20s : ${GREEN}%s${NC}\n" "PASS" "$PASS_COUNT"
printf "  %-20s : ${RED}%s${NC}\n" "FAIL" "$FAIL_COUNT"
printf "  %-20s : ${YELLOW}%s${NC}\n" "WARN" "$WARN_COUNT"
printf "  %-20s : ${RED}%s${NC}\n" "ERROR" "$ERROR_COUNT"
printf "  %-20s : ${BOLD}%s%%${NC}\n" "Compliance Score" "$SCORE"
printf "  %-20s : %s\n" "CSV Report" "$(basename "$REPORT_CSV")"
echo -e "${BLUE}========================================================================${NC}"

# Liệt kê nhanh các tiêu chí FAIL/WARN/ERROR để quản trị viên xử lý
if [[ "$FAIL_COUNT" -gt 0 || "$WARN_COUNT" -gt 0 || "$ERROR_COUNT" -gt 0 ]]; then
    echo -e "\n${YELLOW}${BOLD}[ACTION REQUIRED] Danh sách các tiêu chí chưa đạt (FAIL / WARN / ERROR):${NC}"
    awk -F'","' 'NR>1 && ($5=="FAIL" || $5=="WARN" || $5=="ERROR") {
        gsub(/^"/, "", $2); gsub(/"$/, "", $7);
        printf "  - [%-5s] CIS %-6s : %s\n", $5, $2, $7
    }' "$REPORT_CSV"
fi

echo ""
log_info "Hoàn tất quá trình kiểm tra! Tệp CSV đã được lưu tại: ${REPORT_CSV}"
