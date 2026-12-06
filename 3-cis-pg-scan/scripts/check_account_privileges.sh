#!/usr/bin/env bash
# ==============================================================================
# Module 2: Kiểm tra Tài khoản & Phân quyền SQL (User Access & Authorization)
# Phụ trách: Võ Lê Uyên Trang | Chuẩn CIS PostgreSQL 16 Benchmark v1.1.0
# Bao gồm 6 tiêu chí: CIS 4.3, 4.4, 4.5, 4.6, 4.7, 4.9
# ==============================================================================

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if ! declare -F record_result >/dev/null; then
    source "${BASE_DIR}/utils/common_functions.sh"
fi

if [[ -z "$REPORT_CSV" ]]; then
    TS=$(date +"%Y-%m-%d_%H-%M-%S")
    export REPORT_CSV="${BASE_DIR}/reports/account_privileges_report_${TS}.csv"
    init_csv "$REPORT_CSV"
fi

# ------------------------------------------------------------------------------
# CIS 4.3 - Ensure excessive administrative privileges are revoked (Manual - L1)
# ------------------------------------------------------------------------------
check_cis_4_3() {
    local cid="4.3"
    local title="Ensure excessive administrative privileges are revoked"
    local level="Level 1"
    local sql="SELECT coalesce(string_agg(rolname, ', '), '') FROM pg_roles WHERE (rolsuper = true OR rolcreaterole = true OR rolcreatedb = true) AND rolname != 'postgres' AND rolname NOT LIKE 'pg_%';"
    local out

    if ! out=$(run_remote_psql "$sql"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn pg_roles để kiểm tra đặc quyền quản trị"
        return
    fi

    if [[ -z "$out" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "Only postgres" "Chỉ duy nhất tài khoản quản trị postgres nắm giữ đặc quyền cao"
    else
        record_result "$cid" "$title" "$level" "FAIL" "$out" "Phát hiện tài khoản dư thừa đặc quyền (SUPERUSER/CREATEROLE/CREATEDB)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 4.4 - Lock Out Accounts if Not Currently in Use (Manual - Level 1)
# Kiểm tra theo chính sách tài khoản lab (%inactive%, %test%, %temp%)
# ------------------------------------------------------------------------------
check_cis_4_4() {
    local cid="4.4"
    local title="Lock Out Accounts if Not Currently in Use"
    local level="Level 1"
    local sql="SELECT coalesce(string_agg(rolname, ', '), '') FROM pg_roles WHERE rolcanlogin = true AND (rolname LIKE '%inactive%' OR rolname LIKE '%test%' OR rolname LIKE '%temp%');"
    local out

    if ! out=$(run_remote_psql "$sql"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn danh sách tài khoản không hoạt động"
        return
    fi

    if [[ -z "$out" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "No active dormant accounts" "Không có tài khoản ngưng sử dụng (theo chính sách lab) nào còn quyền đăng nhập"
    else
        record_result "$cid" "$title" "$level" "FAIL" "$out (rolcanlogin=t)" "Tài khoản không sử dụng vẫn đang mở quyền đăng nhập (cần NOLOGIN)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 4.5 - Ensure excessive function privileges are revoked (Automated - L1)
# ------------------------------------------------------------------------------
check_cis_4_5() {
    local cid="4.5"
    local title="Ensure excessive function privileges are revoked"
    local level="Level 1"
    local sql="SELECT coalesce(string_agg(p.proname, ', '), '') FROM pg_proc p JOIN pg_namespace n ON p.pronamespace = n.oid WHERE p.prosecdef = true AND n.nspname NOT IN ('pg_catalog', 'information_schema') AND p.proname NOT LIKE 'pgaudit%';"
    local out

    if ! out=$(run_remote_psql "$sql" "$DB_NAME"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn pg_proc trong ${DB_NAME}"
        return
    fi

    if [[ -z "$out" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "0 SECURITY DEFINER funcs" "Không tồn tại hàm nghiệp vụ dùng đặc quyền leo thang SECURITY DEFINER"
    else
        record_result "$cid" "$title" "$level" "FAIL" "$out" "Phát hiện hàm chạy với SECURITY DEFINER (cần chuyển sang SECURITY INVOKER hoặc thu hồi quyền EXECUTE)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 4.6 - Ensure excessive DML privileges are revoked (Manual - Level 1)
# Kiểm tra theo ma trận phân quyền lab: app_reader chỉ được phép SELECT
# ------------------------------------------------------------------------------
check_cis_4_6() {
    local cid="4.6"
    local title="Ensure excessive DML privileges are revoked"
    local level="Level 1"
    local tbl_exists role_exists

    if ! tbl_exists=$(run_remote_psql "SELECT coalesce(to_regclass('public.employees')::text, '');" "$DB_NAME"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra sự tồn tại của bảng employees trong ${DB_NAME}"
        return
    fi

    if [[ -z "$tbl_exists" ]]; then
        record_result "$cid" "$title" "$level" "WARN" "Table employees not found" "Không tìm thấy bảng mẫu employees trong ${DB_NAME}"
        return
    fi

    if ! role_exists=$(run_remote_psql "SELECT count(*) FROM pg_roles WHERE rolname = 'app_reader';"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra sự tồn tại của role app_reader"
        return
    fi

    if [[ "${role_exists:-0}" -eq 0 ]]; then
        record_result "$cid" "$title" "$level" "WARN" "Role app_reader not found" "Không tìm thấy role app_reader để đối chiếu"
        return
    fi

    local sql="SELECT concat_ws(', ', CASE WHEN has_table_privilege('app_reader','employees','insert') THEN 'INSERT' END, CASE WHEN has_table_privilege('app_reader','employees','update') THEN 'UPDATE' END, CASE WHEN has_table_privilege('app_reader','employees','delete') THEN 'DELETE' END);"
    local out
    if ! out=$(run_remote_psql "$sql" "$DB_NAME"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra quyền DML của app_reader trên bảng employees"
        return
    fi

    if [[ -z "$out" ]]; then
        record_result "$cid" "$title" "$level" "PASS" "app_reader: SELECT only" "Tài khoản app_reader chỉ có quyền đọc, không dư quyền INSERT/UPDATE/DELETE"
    else
        record_result "$cid" "$title" "$level" "FAIL" "app_reader has: $out" "Tài khoản chỉ đọc bị cấp dư quyền DML trên bảng employees"
    fi
}

# ------------------------------------------------------------------------------
# CIS 4.7 - Ensure Row Level Security (RLS) is configured correctly (Manual - L1)
# Theo CIS v1.1.0 trang 112: kiểm tra relrowsecurity, pg_policy (cho cả reader/writer) và NOBYPASSRLS
# ------------------------------------------------------------------------------
check_cis_4_7() {
    local cid="4.7"
    local title="Ensure Row Level Security (RLS) is configured correctly"
    local level="Level 1"
    local sql="SELECT c.relrowsecurity || '|' || (SELECT count(*) FROM pg_policies WHERE tablename = 'employees') || '|' || (SELECT coalesce(string_agg(rolname, ','), '') FROM pg_roles WHERE rolbypassrls = true AND rolsuper = false AND rolname NOT LIKE 'pg_%') FROM pg_class c WHERE c.relname = 'employees';"
    local out

    if ! out=$(run_remote_psql "$sql" "$DB_NAME"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể truy vấn cấu hình RLS trên bảng employees"
        return
    fi

    if [[ -z "$out" ]]; then
        record_result "$cid" "$title" "$level" "FAIL" "Table employees missing" "Không tìm thấy bảng employees để kiểm tra RLS"
        return
    fi

    local rls_on policy_cnt bypass_roles rest
    rls_on="${out%%|*}"
    rest="${out#*|}"
    policy_cnt="${rest%%|*}"
    bypass_roles="${rest#*|}"

    if [[ -n "$bypass_roles" ]]; then
        record_result "$cid" "$title" "$level" "FAIL" "BYPASSRLS: $bypass_roles" "Phát hiện tài khoản thường có đặc quyền BYPASSRLS vượt mặt chính sách RLS"
    elif [[ ( "$rls_on" == "t" || "$rls_on" == "true" ) && "$policy_cnt" -ge 2 ]]; then
        record_result "$cid" "$title" "$level" "PASS" "RLS=on, policies=${policy_cnt}, bypass=none" "Bảng employees đã bật RLS, có đầy đủ policy cho reader/writer và không cấp BYPASSRLS trái phép"
    else
        record_result "$cid" "$title" "$level" "FAIL" "RLS=${rls_on}, policies=${policy_cnt}" "Bảng employees chưa bật RLS hoặc thiếu chính sách bảo vệ cho các role ứng dụng (yêu cầu >=2 policies)"
    fi
}

# ------------------------------------------------------------------------------
# CIS 4.9 - Make use of predefined roles (Manual - Level 1)
# ------------------------------------------------------------------------------
check_cis_4_9() {
    local cid="4.9"
    local title="Make use of predefined roles"
    local level="Level 1"
    local role_exists

    if ! role_exists=$(run_remote_psql "SELECT count(*) FROM pg_roles WHERE rolname = 'monitor_dba';"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra role monitor_dba"
        return
    fi
    if [[ "${role_exists:-0}" -eq 0 ]]; then
        record_result "$cid" "$title" "$level" "WARN" "monitor_dba not found" "Không tìm thấy tài khoản giám sát monitor_dba"
        return
    fi

    local sql="SELECT r.rolsuper || '|' || (SELECT count(*) FROM pg_auth_members am JOIN pg_roles pr ON pr.oid = am.roleid WHERE pr.rolname = 'pg_monitor' AND am.member = r.oid) FROM pg_roles r WHERE r.rolname = 'monitor_dba';"
    local out
    if ! out=$(run_remote_psql "$sql"); then
        record_result "$cid" "$title" "$level" "ERROR" "SSH/SQL Error" "Không thể kiểm tra membership pg_monitor của monitor_dba"
        return
    fi

    local is_super has_monitor
    is_super="${out%%|*}"
    has_monitor="${out##*|}"

    if [[ ( "$is_super" == "f" || "$is_super" == "false" ) && "$has_monitor" -ge 1 ]]; then
        record_result "$cid" "$title" "$level" "PASS" "pg_monitor (non-super)" "Tài khoản giám sát sử dụng role dựng sẵn pg_monitor thay cho Superuser"
    else
        record_result "$cid" "$title" "$level" "FAIL" "super=${is_super}, pg_monitor=${has_monitor}" "Tài khoản giám sát chưa dùng predefined role pg_monitor hoặc vẫn giữ Superuser"
    fi
}

# Thực thi tất cả 6 bài kiểm tra trong Module 2
check_cis_4_3
check_cis_4_4
check_cis_4_5
check_cis_4_6
check_cis_4_7
check_cis_4_9
