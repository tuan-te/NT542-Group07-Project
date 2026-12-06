#!/usr/bin/env bash
# ==============================================================================
# Module 4: Kiểm tra Nhật ký & Kiểm toán (Logging & Auditing)
# Phụ trách: Huỳnh Minh Tú | Chuẩn CIS PostgreSQL 16 Benchmark v1.1.0
# Bao gồm 7 tiêu chí: CIS 3.1.2, 3.1.3, 3.1.6, 3.1.14, 3.1.20, 3.1.21, 3.2
# ==============================================================================

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if ! declare -F record_result >/dev/null; then
    source "${BASE_DIR}/utils/common_functions.sh"
fi

if [[ -z "$REPORT_CSV" ]]; then
    TS=$(date +"%Y-%m-%d_%H-%M-%S")
    export REPORT_CSV="${BASE_DIR}/reports/logging_audit_report_${TS}.csv"
    init_csv "$REPORT_CSV"
fi

# ------------------------------------------------------------------------------
# CIS 3.1.2 - Ensure the log destinations are set correctly (Automated - Level 1)
# ------------------------------------------------------------------------------
check_cis_3_1_2() {
    local cid="3.1.2"
    local title="Ensure the log destinations are set correctly"
    local level="Level 1"
    local val

    if ! val=$(run_remote_psql "SHOW log_destination;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn log_destination"
        return
    fi
    val=$(echo "$val" | tr -d '[:space:]')

    if [[ "$val" =~ (stderr|csvlog|jsonlog|syslog) ]]; then
        record_result "$cid" "$title" "$level" "PASS" "$val" "Đích xuất nhật ký hợp lệ (${val})"
    else
        record_result "$cid" "$title" "$level" "FAIL" "${val:-empty}" "Tham số log_destination chưa được cấu hình đúng chuẩn"
    fi
}

# ------------------------------------------------------------------------------
# CIS 3.1.3 - Ensure the logging collector is enabled (Automated - Level 1)
# ------------------------------------------------------------------------------
check_cis_3_1_3() {
    local cid="3.1.3"
    local title="Ensure the logging collector is enabled"
    local level="Level 1"
    local val

    if ! val=$(run_remote_psql "SHOW logging_collector;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn logging_collector"
        return
    fi
    val=$(echo "$val" | tr -d '[:space:]')

    if [[ "$val" == "on" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "$val" "Tiến trình thu thập nhật ký logging_collector đang bật"
    else
        record_result "$cid" "$title" "$level" "FAIL" "${val:-off}" "logging_collector đang tắt, có nguy cơ mất thông điệp nhật ký"
    fi
}

# ------------------------------------------------------------------------------
# CIS 3.1.6 - Ensure the log file permissions are set correctly (Automated - L1)
# Theo CIS v1.1.0 trang 50: khuyến nghị 0600 (0640 chỉ hợp lệ nếu log_directory ngoài PGDATA)
# ------------------------------------------------------------------------------
check_cis_3_1_6() {
    local cid="3.1.6"
    local title="Ensure the log file permissions are set correctly"
    local level="Level 1"
    local val log_dir

    if ! val=$(run_remote_psql "SHOW log_file_mode;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn log_file_mode"
        return
    fi
    if ! log_dir=$(run_remote_psql "SHOW log_directory;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn log_directory"
        return
    fi
    val=$(echo "$val" | tr -d '[:space:]')
    log_dir=$(echo "$log_dir" | tr -d '[:space:]')

    if [[ "$val" == "0600" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "$val" "Quyền tạo tệp log ở mức nghiêm ngặt tối ưu (0600)"
    elif [[ "$val" == "0640" && "$log_dir" == /* ]]; then
        record_result "$cid" "$title" "$level" "PASS" "${val} (dir=${log_dir})" "Quyền tệp log 0640 hợp lệ do log_directory nằm ngoài thư mục dữ liệu PGDATA"
    else
        record_result "$cid" "$title" "$level" "FAIL" "${val:-Unknown} (dir=${log_dir})" "Quyền tệp log (${val}) không đạt chuẩn CIS (yêu cầu 0600)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 3.1.14 - Ensure the correct messages are written to the server log (L1)
# Theo CIS v1.1.0 trang 66: Best practice là warning (không nên bật debug gây phình log, không đặt error/fatal làm mất cảnh báo)
# ------------------------------------------------------------------------------
check_cis_3_1_14() {
    local cid="3.1.14"
    local title="Ensure the correct messages are written to the server log"
    local level="Level 1"
    local val

    if ! val=$(run_remote_psql "SHOW log_min_messages;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn log_min_messages"
        return
    fi
    val=$(echo "$val" | tr -d '[:space:]')

    case "$val" in
        warning|notice|info)
            record_result "$cid" "$title" "$level" "PASS" "$val" "Mức ghi thông điệp log_min_messages đạt chuẩn CIS (${val}, best practice: warning)"
            ;;
        debug1|debug2|debug3|debug4|debug5)
            record_result "$cid" "$title" "$level" "FAIL" "$val" "Mức log_min_messages (${val}) quá chi tiết (debug), dễ gây phình dung lượng log"
            ;;
        *)
            record_result "$cid" "$title" "$level" "FAIL" "${val:-Unknown}" "Mức log_min_messages (${val}) bỏ sót cảnh báo (yêu cầu warning)"
            ;;
    esac
}

# ------------------------------------------------------------------------------
# CIS 3.1.20 - Ensure 'log_connections' is enabled (Automated - Level 1)
# ------------------------------------------------------------------------------
check_cis_3_1_20() {
    local cid="3.1.20"
    local title="Ensure 'log_connections' is enabled"
    local level="Level 1"
    local val

    if ! val=$(run_remote_psql "SHOW log_connections;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn log_connections"
        return
    fi
    val=$(echo "$val" | tr -d '[:space:]')

    if [[ "$val" == "on" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "$val" "Đã bật ghi nhật ký các phiên kết nối tới DB"
    else
        record_result "$cid" "$title" "$level" "FAIL" "${val:-off}" "Chưa bật log_connections, không truy vết được các lần đăng nhập"
    fi
}

# ------------------------------------------------------------------------------
# CIS 3.1.21 - Ensure 'log_disconnections' is enabled (Automated - Level 1)
# ------------------------------------------------------------------------------
check_cis_3_1_21() {
    local cid="3.1.21"
    local title="Ensure 'log_disconnections' is enabled"
    local level="Level 1"
    local val

    if ! val=$(run_remote_psql "SHOW log_disconnections;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn log_disconnections"
        return
    fi
    val=$(echo "$val" | tr -d '[:space:]')

    if [[ "$val" == "on" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "$val" "Đã bật ghi nhật ký thời điểm và thời lượng ngắt kết nối"
    else
        record_result "$cid" "$title" "$level" "FAIL" "${val:-off}" "Chưa bật log_disconnections"
    fi
}

# ------------------------------------------------------------------------------
# CIS 3.2 - Ensure the PostgreSQL Audit Extension (pgAudit) is enabled (L1)
# ------------------------------------------------------------------------------
check_cis_3_2() {
    local cid="3.2"
    local title="Ensure the PostgreSQL Audit Extension (pgAudit) is enabled"
    local level="Level 1"
    local preload ext_cnt

    if ! preload=$(run_remote_psql "SHOW shared_preload_libraries;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn shared_preload_libraries"
        return
    fi
    if ! ext_cnt=$(run_remote_psql "SELECT count(*) FROM pg_extension WHERE extname = 'pgaudit';" "$DB_NAME"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra pg_extension trong ${DB_NAME}"
        return
    fi
    preload=$(echo "$preload" | tr -d '[:space:]')
    ext_cnt=$(echo "$ext_cnt" | tr -d '[:space:]')

    if [[ "$preload" == *"pgaudit"* && "${ext_cnt:-0}" -ge 1 ]]; then
        record_result "$cid" "$title" "$level" "PASS" "preload=pgaudit, ext=1" "Extension pgAudit đã được nạp và kích hoạt trong ${DB_NAME}"
    else
        record_result "$cid" "$title" "$level" "FAIL" "preload=${preload:-none}, ext=${ext_cnt:-0}" "pgAudit chưa được nạp vào shared_preload_libraries hoặc chưa CREATE EXTENSION"
    fi
}

# Thực thi tất cả 7 bài kiểm tra trong Module 4
check_cis_3_1_2
check_cis_3_1_3
check_cis_3_1_6
check_cis_3_1_14
check_cis_3_1_20
check_cis_3_1_21
check_cis_3_2
