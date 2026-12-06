#!/usr/bin/env bash
# =============================================================================
# Module 1: Kiểm tra An toàn Hệ điều hành & Quyền tệp tin (OS & File Permissions)
# Phụ trách: Tạ Quốc Tuấn (Leader) | Chuẩn CIS PostgreSQL 16 Benchmark v1.1.0
# Bao gồm 5 tiêu chí: CIS 1.4, 2.1, 2.2, 2.3, 2.4
# =============================================================================

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if ! declare -F record_result >/dev/null; then
    source "${BASE_DIR}/utils/common_functions.sh"
fi

# Nếu chạy lẻ file này mà chưa có REPORT_CSV thì tạo file riêng
if [[ -z "$REPORT_CSV" ]]; then
    TS=$(date +"%Y-%m-%d_%H-%M-%S")
    export REPORT_CSV="${BASE_DIR}/reports/os_file_report_${TS}.csv"
    init_csv "$REPORT_CSV"
fi

# ------------------------------------------------------------------------------
# CIS 1.4 - Ensure Data Cluster Initialized Successfully (Automated - Level 1)
# ------------------------------------------------------------------------------
check_cis_1_4() {
    local cid="1.4"
    local title="Ensure Data Cluster Initialized Successfully"
    local level="Level 1"
    local out

    if ! out=$(run_remote_cmd "pg_lsclusters -h"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/CMD Error" "Không thể thực thi pg_lsclusters trên máy đích"
        return
    fi

    if echo "$out" | grep -qE "5432[[:space:]]+online[[:space:]]+postgres"; then
        local ver_cluster
        ver_cluster=$(echo "$out" | awk '{print $1"/"$2" ("$4")"}' | head -n1)
        record_result "$cid" "$title" "$level" "PASS" "$ver_cluster" "Cluster PostgreSQL đang hoạt động online trên cổng 5432"
    else
        local actual="${out:-Cluster not found or offline}"
        record_result "$cid" "$title" "$level" "FAIL" "$actual" "Cụm PostgreSQL không ở trạng thái online trên cổng 5432"
    fi
}

# ------------------------------------------------------------------------------
# CIS 2.1 - Ensure the file permissions mask is correct (Manual - Level 1)
# Kiểm tra theo shell profile của user postgres (sudo -iu postgres umask)
# ------------------------------------------------------------------------------
check_cis_2_1() {
    local cid="2.1"
    local title="Ensure the file permissions mask is correct"
    local level="Level 1"
    local umask_val

    if ! umask_val=$(run_remote_cmd "sudo -iu postgres umask"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/CMD Error" "Không thể kiểm tra umask của tài khoản postgres"
        return
    fi
    umask_val=$(echo "$umask_val" | tr -d '[:space:]')

    if [[ "$umask_val" == "0077" || "$umask_val" == "077" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "$umask_val" "Mặt nạ phân quyền umask trong login profile của user postgres đạt chuẩn 0077"
    else
        record_result "$cid" "$title" "$level" "FAIL" "${umask_val:-Unknown}" "umask trong login profile hiện tại quá mở (yêu cầu 0077 để bảo vệ tệp mới tạo)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 2.2 - Ensure extension directory has appropriate ownership and permissions
# ------------------------------------------------------------------------------
check_cis_2_2() {
    local cid="2.2"
    local title="Ensure extension directory has appropriate ownership and permissions"
    local level="Level 1"
    local ext_dir="/usr/share/postgresql/16/extension"
    local stat_out

    if ! stat_out=$(run_remote_cmd "if [ -d '${ext_dir}' ]; then stat -c '%a %U:%G' '${ext_dir}'; else echo 'MISSING'; fi"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/CMD Error" "Không thể kiểm tra quyền thư mục ${ext_dir}"
        return
    fi

    if [[ "$stat_out" == "MISSING" || -z "$stat_out" ]]; then
        record_result "$cid" "$title" "$level" "FAIL" "Not found" "Không tìm thấy thư mục ${ext_dir}"
        return
    fi

    local perms owner
    perms=$(echo "$stat_out" | awk '{print $1}')
    owner=$(echo "$stat_out" | awk '{print $2}')

    if [[ "$owner" == "root:root" && "$perms" -le 755 ]]; then
        record_result "$cid" "$title" "$level" "PASS" "${perms} ${owner}" "Thư mục extension thuộc root:root và quyền <= 755"
    else
        record_result "$cid" "$title" "$level" "FAIL" "${perms} ${owner}" "Quyền hoặc chủ sở hữu thư mục extension không an toàn (yêu cầu <=755 root:root)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 2.3 - Disable PostgreSQL Command History (Automated - Level 1)
# ------------------------------------------------------------------------------
check_cis_2_3() {
    local cid="2.3"
    local title="Disable PostgreSQL Command History"
    local level="Level 1"
    local pg_hist ubuntu_hist

    if ! pg_hist=$(run_remote_cmd "sudo readlink -f /var/lib/postgresql/.psql_history"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/CMD Error" "Không thể kiểm tra /var/lib/postgresql/.psql_history"
        return
    fi
    if ! ubuntu_hist=$(run_remote_cmd "if [ -e /home/ubuntu/.psql_history ] || [ -L /home/ubuntu/.psql_history ]; then readlink -f /home/ubuntu/.psql_history; else echo 'none'; fi"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/CMD Error" "Không thể kiểm tra /home/ubuntu/.psql_history"
        return
    fi

    if [[ "$pg_hist" == "/dev/null" ]] && [[ "$ubuntu_hist" == "/dev/null" || "$ubuntu_hist" == "none" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "postgres->/dev/null" "Tệp lịch sử .psql_history đã được vô hiệu hóa trỏ về /dev/null"
    else
        record_result "$cid" "$title" "$level" "FAIL" "pg:${pg_hist:-missing} ubuntu:${ubuntu_hist}" "Tệp .psql_history chưa trỏ về /dev/null, có nguy cơ lộ mật khẩu lệnh psql"
    fi
}

# ------------------------------------------------------------------------------
# CIS 2.4 - Ensure Passwords are Not Stored in the service file (Manual - L1)
# Theo CIS v1.1.0 trang 38: kiểm tra connection service files (.pg_service.conf / pg_service.conf)
# và rà bổ sung các tệp systemd service
# ------------------------------------------------------------------------------
check_cis_2_4() {
    local cid="2.4"
    local title="Ensure Passwords are Not Stored in the service file"
    local level="Level 1"
    local raw_out match_out

    if ! raw_out=$(run_remote_cmd "sudo find / -xdev \( -name '.pg_service.conf' -o -name 'pg_service.conf' \) -type f -exec grep -HnEi '^[[:space:]]*password[[:space:]]*=' {} + 2>/dev/null; sudo grep -rnEi '(PGPASSWORD|password[[:space:]]*=)' /lib/systemd/system/postgresql* /etc/systemd/system/postgresql* 2>/dev/null; echo '__CHECK_OK__'"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/CMD Error" "Không thể rà soát .pg_service.conf và tệp service trên máy đích"
        return
    fi

    if [[ "$raw_out" != *"__CHECK_OK__"* ]]; then
        record_result "$cid" "$title" "$level" "ERROR" "Incomplete output" "Lệnh kiểm tra tệp service không hoàn tất"
        return
    fi

    match_out=$(echo "$raw_out" | grep -v "^__CHECK_OK__$" || true)

    if [[ -z "$match_out" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "No plaintext password" "Không phát hiện mật khẩu lưu trong connection service files (.pg_service.conf) hay systemd service"
    else
        record_result "$cid" "$title" "$level" "FAIL" "Password found in service file" "Phát hiện mật khẩu dạng rõ trong tệp service (.pg_service.conf hoặc systemd)"
    fi
}

# Thực thi tất cả 5 bài kiểm tra trong Module 1
check_cis_1_4
check_cis_2_1
check_cis_2_2
check_cis_2_3
check_cis_2_4
