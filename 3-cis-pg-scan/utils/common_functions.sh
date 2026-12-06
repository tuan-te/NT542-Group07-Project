#!/usr/bin/env bash
# ==============================================================================
# Thư viện hàm dùng chung cho CIS PostgreSQL 16 Audit Framework
# Nhóm 7 - NT542.R12
# ==============================================================================

# Màu sắc hiển thị trên Terminal
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[1;33m'
export BLUE='\033[0;34m'
export CYAN='\033[0;36m'
export BOLD='\033[1m'
export NC='\033[0m' # No Color

# Thông số kết nối mặc định (có thể ghi đè từ master_cis_scan.sh)
export TARGET_IP="${TARGET_IP:-10.0.10.50}"
export SSH_USER="${SSH_USER:-ubuntu}"
export SSH_KEY="${SSH_KEY:-$HOME/.ssh/cis_pg_key}"
export DB_NAME="${DB_NAME:-nt542_db}"

# Hàm in log thông tin
log_info() {
    echo -e "${CYAN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Hàm thực thi lệnh hệ điều hành từ xa qua SSH
run_remote_cmd() {
    local cmd="$1"
    ssh -i "$SSH_KEY" -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=5 \
        "${SSH_USER}@${TARGET_IP}" "$cmd" 2>/dev/null
}

# Hàm thực thi truy vấn PostgreSQL từ xa qua SSH (trả về dữ liệu thô không header)
run_remote_psql() {
    local sql="$1"
    local db="${2:-postgres}"
    ssh -i "$SSH_KEY" -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=5 \
        "${SSH_USER}@${TARGET_IP}" "sudo -u postgres psql -d \"$db\" -v ON_ERROR_STOP=1 -X -A -t -c \"$sql\"" 2>/dev/null
}

# Hàm khởi tạo file báo cáo CSV chuẩn 7 cột (kèm UTF-8 BOM để mở Excel không lỗi font tiếng Việt)
init_csv() {
    local csv_path="$1"
    mkdir -p "$(dirname "$csv_path")"
    printf '\xEF\xBB\xBF' > "$csv_path"
    echo "Target_IP,Control_ID,Control_Title,Profile_Level,Status,Actual_Value,Finding" >> "$csv_path"
}

# Hàm chuẩn hóa chuỗi cho CSV (thay dấu " thành "" và bọc trong "")
escape_csv() {
    local val="$1"
    val="${val//\"/\"\"}"
    val="${val//$'\n'/ }"
    val="${val//$'\r'/}"
    echo "\"$val\""
}

# Hàm ghi nhận kết quả kiểm tra (In ra Terminal + Ghi vào CSV)
# Cú pháp: record_result <Control_ID> <Title> <Level> <Status> <Actual_Value> <Finding>
record_result() {
    local cid="$1"
    local title="$2"
    local level="$3"
    local status="$4"
    local actual="$5"
    local finding="$6"

    # In màu ra Terminal
    case "$status" in
        PASS)
            echo -e "  ${GREEN}[PASS]${NC} ${BOLD}CIS ${cid}${NC} - ${title} (${actual})"
            ;;
        FAIL)
            echo -e "  ${RED}[FAIL]${NC} ${BOLD}CIS ${cid}${NC} - ${title} -> ${RED}${finding}${NC} (Actual: ${actual})"
            ;;
        WARN)
            echo -e "  ${YELLOW}[WARN]${NC} ${BOLD}CIS ${cid}${NC} - ${title} -> ${YELLOW}${finding}${NC} (Actual: ${actual})"
            ;;
        ERROR)
            echo -e "  ${RED}[ERROR]${NC} ${BOLD}CIS ${cid}${NC} - ${title} -> ${RED}${finding}${NC} (Actual: ${actual})"
            ;;
        *)
            echo -e "  [INFO] ${BOLD}CIS ${cid}${NC} - ${title} (${actual})"
            ;;
    esac

    # Ghi vào file CSV nếu biến REPORT_CSV đã được thiết lập
    if [[ -n "$REPORT_CSV" ]]; then
        local c_ip c_id c_title c_lvl c_stat c_act c_find
        c_ip=$(escape_csv "$TARGET_IP")
        c_id=$(escape_csv "$cid")
        c_title=$(escape_csv "$title")
        c_lvl=$(escape_csv "$level")
        c_stat=$(escape_csv "$status")
        c_act=$(escape_csv "$actual")
        c_find=$(escape_csv "$finding")
        echo "${c_ip},${c_id},${c_title},${c_lvl},${c_stat},${c_act},${c_find}" >> "$REPORT_CSV"
    fi
}
