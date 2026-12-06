#!/usr/bin/env bash
# ==============================================================================
# Module 3: Kiểm tra Mạng, Xác thực & Replication (Network, Auth & Replication)
# Phụ trách: Bùi Nhật Khánh | Chuẩn CIS PostgreSQL 16 Benchmark v1.1.0
# Bao gồm 8 tiêu chí: CIS 5.2, 5.3, 5.4, 5.5, 6.8, 6.9, 7.1, 7.5
# ==============================================================================

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if ! declare -F record_result >/dev/null; then
    source "${BASE_DIR}/utils/common_functions.sh"
fi

if [[ -z "$REPORT_CSV" ]]; then
    TS=$(date +"%Y-%m-%d_%H-%M-%S")
    export REPORT_CSV="${BASE_DIR}/reports/network_auth_report_${TS}.csv"
    init_csv "$REPORT_CSV"
fi

# ------------------------------------------------------------------------------
# CIS 5.2 - Ensure PostgreSQL is Bound to an IP Address (Manual - Level 1)
# ------------------------------------------------------------------------------
check_cis_5_2() {
    local cid="5.2"
    local title="Ensure PostgreSQL is Bound to an IP Address"
    local level="Level 1"
    local val

    if ! val=$(run_remote_psql "SHOW listen_addresses;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn listen_addresses từ máy đích"
        return
    fi
    val=$(echo "$val" | tr -d '[:space:]')

    if [[ -z "$val" || "$val" == "*" || "$val" == "0.0.0.0" || "$val" == "::" ]]; then
        record_result "$cid" "$title" "$level" "FAIL" "${val:-empty}" "listen_addresses đang mở trên mọi giao diện mạng (yêu cầu chỉ định IP cụ thể)"
    else
        record_result "$cid" "$title" "$level" "PASS" "$val" "PostgreSQL đã được giới hạn lắng nghe trên địa chỉ IP cụ thể"
    fi
}

# ------------------------------------------------------------------------------
# CIS 5.3 - Ensure login via "local" UNIX Domain Socket is configured correctly
# ------------------------------------------------------------------------------
check_cis_5_3() {
    local cid="5.3"
    local title="Ensure login via local UNIX Domain Socket is configured correctly"
    local level="Level 1"
    local methods

    if ! methods=$(run_remote_psql "SELECT coalesce(string_agg(auth_method, ','), '') FROM pg_hba_file_rules WHERE type = 'local' AND error IS NULL;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể đọc pg_hba_file_rules cho kết nối local"
        return
    fi

    if [[ -z "$methods" ]]; then
        record_result "$cid" "$title" "$level" "WARN" "No local rules" "Không tìm thấy quy tắc local trong pg_hba.conf"
        return
    fi

    if echo "$methods" | grep -qE "(trust|password|md5)"; then
        record_result "$cid" "$title" "$level" "FAIL" "$methods" "Phát hiện quy tắc local dùng phương thức yếu (trust/password/md5), yêu cầu peer"
    else
        record_result "$cid" "$title" "$level" "PASS" "$methods" "Mọi kết nối local UNIX socket đều dùng cơ chế xác thực an toàn"
    fi
}

# ------------------------------------------------------------------------------
# CIS 5.4 - Ensure login via "host" TCP/IP Socket is configured correctly (L1)
# ------------------------------------------------------------------------------
check_cis_5_4() {
    local cid="5.4"
    local title="Ensure login via host TCP/IP Socket is configured correctly"
    local level="Level 1"
    local weak_rules all_methods

    if ! weak_rules=$(run_remote_psql "SELECT coalesce(string_agg(type || ':' || coalesce(address,'') || ':' || auth_method, '; '), '') FROM pg_hba_file_rules WHERE type IN ('host','hostssl','hostnossl') AND auth_method IN ('trust','password','md5','ident') AND error IS NULL;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn pg_hba_file_rules cho quy tắc TCP/IP yếu"
        return
    fi
    if ! all_methods=$(run_remote_psql "SELECT coalesce(string_agg(DISTINCT auth_method, ', '), '') FROM pg_hba_file_rules WHERE type IN ('host','hostssl','hostnossl') AND error IS NULL;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể liệt kê auth_method của kết nối TCP/IP"
        return
    fi

    if [[ -z "$weak_rules" && -n "$all_methods" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "$all_methods" "Các kết nối TCP/IP đều sử dụng phương thức xác thực mạnh (scram-sha-256)"
    elif [[ -n "$weak_rules" ]]; then
        record_result "$cid" "$title" "$level" "FAIL" "$weak_rules" "Phát hiện quy tắc TCP/IP sử dụng phương thức yếu (trust/md5/password/ident)"
    else
        record_result "$cid" "$title" "$level" "WARN" "No host rules" "Không tìm thấy quy tắc host trong pg_hba.conf"
    fi
}

# ------------------------------------------------------------------------------
# CIS 5.5 - Ensure per-account connection limits are used (Automated - Level 1)
# ------------------------------------------------------------------------------
check_cis_5_5() {
    local cid="5.5"
    local title="Ensure per-account connection limits are used"
    local level="Level 1"
    local unlimited

    if ! unlimited=$(run_remote_psql "SELECT coalesce(string_agg(rolname, ', '), '') FROM pg_roles WHERE rolcanlogin = true AND rolconnlimit = -1 AND rolname NOT LIKE 'pg_%';"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra rolconnlimit trong pg_roles"
        return
    fi

    if [[ -z "$unlimited" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "All login roles limited" "Tất cả các tài khoản đăng nhập đều đã được đặt giới hạn kết nối (lưu ý: superuser postgres được miễn cưỡng chế ở runtime)"
    else
        record_result "$cid" "$title" "$level" "FAIL" "Unlimited: $unlimited" "Còn tài khoản đăng nhập chưa đặt giới hạn kết nối (rolconnlimit = -1)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 6.8 - Ensure TLS is enabled and configured correctly (Automated - Level 1)
# ------------------------------------------------------------------------------
check_cis_6_8() {
    local cid="6.8"
    local title="Ensure TLS is enabled and configured correctly"
    local level="Level 1"
    local ssl_status

    if ! ssl_status=$(run_remote_psql "SHOW ssl;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn tham số ssl"
        return
    fi
    ssl_status=$(echo "$ssl_status" | tr -d '[:space:]')

    if [[ "$ssl_status" == "on" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "ssl=on" "Mã hóa kết nối TLS/SSL đã được bật trên máy chủ"
    else
        record_result "$cid" "$title" "$level" "FAIL" "ssl=${ssl_status:-off}" "Chức năng mã hóa TLS/SSL đang tắt (ssl=off)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 6.9 - Ensure the TLSv1.0 and TLSv1.1 Protocols are Disabled (Automated - L1)
# ------------------------------------------------------------------------------
check_cis_6_9() {
    local cid="6.9"
    local title="Ensure the TLSv1.0 and TLSv1.1 Protocols are Disabled"
    local level="Level 1"
    local min_tls

    if ! min_tls=$(run_remote_psql "SHOW ssl_min_protocol_version;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn ssl_min_protocol_version"
        return
    fi
    min_tls=$(echo "$min_tls" | tr -d '[:space:]')

    if [[ "$min_tls" == "TLSv1.2" || "$min_tls" == "TLSv1.3" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "$min_tls" "Đã vô hiệu hóa các giao thức TLSv1.0 và TLSv1.1 lỗi thời"
    else
        record_result "$cid" "$title" "$level" "FAIL" "${min_tls:-Unknown}" "Phiên bản TLS tối thiểu quá thấp (yêu cầu TLSv1.2 hoặc TLSv1.3)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 7.1 - Ensure a replication-only user is created and used (Manual - Level 1)
# ------------------------------------------------------------------------------
check_cis_7_1() {
    local cid="7.1"
    local title="Ensure a replication-only user is created and used for streaming replication"
    local level="Level 1"
    local rep_roles super_rep rep_hba_ssl rep_hba_plain in_recovery active_user

    if ! rep_roles=$(run_remote_psql "SELECT coalesce(string_agg(rolname, ', '), '') FROM pg_roles WHERE rolreplication = true AND rolsuper = false AND rolname != 'postgres';"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra role replication trong pg_roles"
        return
    fi
    if ! super_rep=$(run_remote_psql "SELECT coalesce(string_agg(rolname, ', '), '') FROM pg_roles WHERE rolreplication = true AND rolsuper = true AND rolname != 'postgres';"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra quyền superuser của role replication"
        return
    fi
    if ! rep_hba_ssl=$(run_remote_psql "SELECT count(*) FROM pg_hba_file_rules WHERE type = 'hostssl' AND 'replication' = ANY(database) AND auth_method = 'scram-sha-256' AND error IS NULL;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra quy tắc hostssl replication trong pg_hba_file_rules"
        return
    fi
    if ! rep_hba_plain=$(run_remote_psql "SELECT count(*) FROM pg_hba_file_rules WHERE type IN ('host','hostnossl') AND 'replication' = ANY(database) AND error IS NULL;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra quy tắc replication không mã hóa trong pg_hba_file_rules"
        return
    fi
    if ! in_recovery=$(run_remote_psql "SELECT pg_is_in_recovery();"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể xác định vai trò Primary/Standby"
        return
    fi

    in_recovery=$(echo "$in_recovery" | tr -d '[:space:]')
    rep_hba_ssl=$(echo "$rep_hba_ssl" | tr -d '[:space:]')
    rep_hba_plain=$(echo "$rep_hba_plain" | tr -d '[:space:]')

    if [[ -n "$super_rep" ]]; then
        record_result "$cid" "$title" "$level" "FAIL" "Superuser rep: $super_rep" "Tài khoản Replication đang bị gán nhầm quyền Superuser"
        return
    elif [[ -z "$rep_roles" ]]; then
        record_result "$cid" "$title" "$level" "FAIL" "None" "Chưa có tài khoản chuyên trách riêng cho Streaming Replication"
        return
    fi

    if [[ "$in_recovery" == "f" ]]; then
        active_user=$(run_remote_psql "SELECT coalesce(string_agg(DISTINCT usename, ', '), '') FROM pg_stat_replication;" || true)
        if [[ -z "$active_user" ]]; then
            record_result "$cid" "$title" "$level" "FAIL" "role=$rep_roles, active=none" "Đã có role replication nhưng chưa có kết nối replication hoạt động"
        elif echo "$active_user" | grep -qw "postgres"; then
            record_result "$cid" "$title" "$level" "FAIL" "active_user=$active_user" "Replication đang chạy bằng tài khoản superuser postgres thay vì replication-only user"
        elif [[ "${rep_hba_ssl:-0}" -ge 1 && "${rep_hba_plain:-0}" -eq 0 ]]; then
            record_result "$cid" "$title" "$level" "PASS" "role=$rep_roles, active=$active_user, hba=hostssl" "Replication sử dụng đúng tài khoản chuyên trách (non-superuser) và ép hostssl"
        else
            record_result "$cid" "$title" "$level" "FAIL" "active=$active_user, hostssl=${rep_hba_ssl}, plain_host=${rep_hba_plain}" "pg_hba.conf chưa ép buộc hostssl riêng cho luồng replication"
        fi
    else
        record_result "$cid" "$title" "$level" "PASS" "Standby: role=$rep_roles (nosuper)" "Node Standby xác nhận có tài khoản chuyên trách Replication (non-superuser)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 7.5 - Ensure streaming replication parameters are configured correctly
# ------------------------------------------------------------------------------
check_cis_7_5() {
    local cid="7.5"
    local title="Ensure streaming replication parameters are configured correctly"
    local level="Level 1"
    local in_recovery wal_level

    if ! in_recovery=$(run_remote_psql "SELECT pg_is_in_recovery();"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn pg_is_in_recovery()"
        return
    fi
    if ! wal_level=$(run_remote_psql "SHOW wal_level;"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn wal_level"
        return
    fi
    in_recovery=$(echo "$in_recovery" | tr -d '[:space:]')
    wal_level=$(echo "$wal_level" | tr -d '[:space:]')

    if [[ "$in_recovery" == "f" ]]; then
        # Node Primary: kiểm tra cả trạng thái streaming lẫn mã hóa TLS thực tế qua pg_stat_ssl
        local rep_ssl
        if ! rep_ssl=$(run_remote_psql "SELECT coalesce(r.client_addr::text || '|' || r.state || '|' || s.ssl::text || '|' || coalesce(s.version,'none'), '') FROM pg_stat_replication r JOIN pg_stat_ssl s ON r.pid = s.pid LIMIT 1;"); then
            record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn pg_stat_replication JOIN pg_stat_ssl"
            return
        fi
        rep_ssl=$(echo "$rep_ssl" | tr -d '[:space:]')

        if [[ "$rep_ssl" == *"|streaming|true|"* && ( "$wal_level" == "replica" || "$wal_level" == "logical" ) ]]; then
            record_result "$cid" "$title" "$level" "PASS" "Primary ($rep_ssl, wal=$wal_level)" "Streaming Replication đang hoạt động và được mã hóa TLS thực tế (pg_stat_ssl=t)"
        elif [[ "$rep_ssl" == *"|streaming|false|"* ]]; then
            record_result "$cid" "$title" "$level" "FAIL" "Primary ($rep_ssl)" "Streaming Replication đang chạy nhưng KHÔNG được mã hóa TLS (ssl=false)"
        else
            record_result "$cid" "$title" "$level" "FAIL" "wal=$wal_level, rep=${rep_ssl:-none}" "Luồng Streaming Replication trên Primary không ở trạng thái streaming có TLS"
        fi
    elif [[ "$in_recovery" == "t" ]]; then
        # Node Standby: kiểm tra wal_receiver đang streaming và conninfo ép sslmode=require/verify-*
        local rx_info
        if ! rx_info=$(run_remote_psql "SELECT coalesce(status || '|' || conninfo, '') FROM pg_stat_wal_receiver LIMIT 1;"); then
            record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn pg_stat_wal_receiver"
            return
        fi

        if [[ "$rx_info" == streaming\|* ]] && echo "$rx_info" | grep -qE "sslmode=(require|verify-ca|verify-full)"; then
            record_result "$cid" "$title" "$level" "PASS" "Standby (streaming + sslmode=require)" "Node Standby đang nhận WAL streaming từ Primary qua kết nối TLS bắt buộc"
        elif [[ "$rx_info" == streaming\|* ]]; then
            record_result "$cid" "$title" "$level" "FAIL" "Standby (streaming, missing sslmode=require)" "Standby đang nhận WAL nhưng primary_conninfo chưa ép buộc sslmode=require"
        else
            record_result "$cid" "$title" "$level" "FAIL" "Standby (wal_receiver=${rx_info:-none})" "Node Standby không kết nối streaming tới Primary"
        fi
    else
        record_result "$cid" "$title" "$level" "FAIL" "Unknown role" "Không xác định được vai trò Primary/Standby của node"
    fi
}

# Thực thi tất cả 8 bài kiểm tra trong Module 3
check_cis_5_2
check_cis_5_3
check_cis_5_4
check_cis_5_5
check_cis_6_8
check_cis_6_9
check_cis_7_1
check_cis_7_5
