# NT542.R12 - CIS PostgreSQL 16 Benchmark Automation (Nhóm 07)

Đồ án môn học **NT542.R12 - Lập trình kịch bản tự động hóa cho quản trị và bảo mật mạng** (Trường Đại học Công nghệ Thông tin, ĐHQG-HCM).  
**Giảng viên hướng dẫn:** ThS. Văn Thiên Luân  
**Tài liệu tham chiếu:** CIS PostgreSQL 16 Benchmark v1.1.0 (06-30-2025)

## 👥 Thành viên thực hiện (Nhóm 07)
| STT | Họ và Tên | MSSV | Vai trò | Phạm vi phụ trách |
| :---: | :--- | :---: | :--- | :--- |
| 1 | **Tạ Quốc Tuấn** | 23521728 | Trưởng nhóm | Core Orchestrator (`master_cis_scan.sh`) & Module 1 (OS/File: `1.4, 2.1-2.4`) |
| 2 | **Bùi Nhật Khánh** | 23520714 | Thành viên | Playbook 1 (Setup Cluster & TLS Replication) & Module 3 (`5.2-5.5, 6.8-6.9, 7.1, 7.5`) |
| 3 | **Võ Lê Uyên Trang** | 24521823 | Thành viên | Playbook 2/3 (SQL/RLS) & Module 2 (`4.3-4.7, 4.9`) |
| 4 | **Huỳnh Minh Tú** | 24521907 | Thành viên | Reporting Engine CSV & Module 4 (`3.1.2-3.1.3, 3.1.6, 3.1.14, 3.1.20-3.1.21, 3.2`) |

---

## 🏗️ Kiến trúc hệ thống (DevSecOps Pipeline)
Hệ thống được triển khai trên **AWS Cloud (VPC `10.0.0.0/16`, Multi-AZ)** gồm 3 máy chủ Ubuntu 24.04 LTS:
* **Bastion / Audit Scanner (`10.0.1.100` - Public Subnet):** Điều phối kiểm định an ninh và chạy Ansible Playbook.
* **PostgreSQL 16 Primary (`10.0.10.50` - Private Subnet 1):** Máy chủ CSDL chính (Read/Write), lưu trữ `nt542_db`.
* **PostgreSQL 16 Standby (`10.0.20.50` - Private Subnet 2):** Máy chủ dự phòng (Read-Only Hot Standby), đồng bộ dữ liệu thời gian thực qua **Streaming Replication mã hóa TLS (`hostssl` + `sslmode=require`)**.

> **Lưu ý bảo mật:** Kết nối từ Scanner tới các node DB qua SSH sử dụng khóa riêng tư (`cis_pg_key`); kết nối nội bộ từ Standby về Primary dùng tệp `.pgpass` (`0600`) và chứng thực `scram-sha-256` trên kênh TLS.

---

## 📂 Cấu trúc thư mục
```text
NT542-Group7-Project/
├── 1-infrastructure/          # [Terraform] Khởi tạo hạ tầng AWS (VPC, Subnets, NAT GW, SG, 3 EC2)
├── 2-configuration/           # [Ansible] Cài đặt cụm PG16, giả lập lỗi (Case 1) & vá lỗi tự động (Case 2)
│   ├── group_vars/all/
│   │   ├── all.yml            # Biến hạ tầng & database dùng chung
│   │   └── secrets.yml.example# Mẫu khai báo mật khẩu (copy thành secrets.yml, bị .gitignore)
│   └── playbooks/             # 01_setup_postgres_cluster, 02_inject_baseline_misconfig, 03_remediate_cis_hardening
├── 3-cis-pg-scan/             # [Bash Scanner] Bộ công cụ quét tự động 26 tiêu chí CIS & xuất CSV (7 cột)
│   ├── master_cis_scan.sh     # Script điều phối trung tâm (Orchestrator)
│   ├── scripts/               # 4 Module kiểm tra độc lập (hỗ trợ trạng thái PASS/FAIL/WARN/ERROR)
│   ├── utils/                 # Thư viện hàm dùng chung (common_functions.sh)
│   └── reports/               # Báo cáo CSV kết xuất tự động
├── .gitignore
├── fetch_reports.sh           # [Local] Tự động tải CSV từ Scanner về máy cá nhân & mở (Git Bash/Mac/Linux)
├── fetch_reports.bat          # [Local] Tự động tải CSV từ Scanner về máy cá nhân & mở (Windows CMD)
└── README.md
```

---

## 🚀 Hướng dẫn triển khai & Chạy thực nghiệm

### Bước 1: Khởi tạo hạ tầng AWS & đẩy mã nguồn lên Scanner
Tại máy tính quản trị (Admin Laptop):
```bash
cd NT542-Group7-Project/1-infrastructure

# Chỉ tạo khóa mới nếu chưa có cis_pg_key (tránh ghi đè khóa cũ)
[ -f cis_pg_key ] || ssh-keygen -t rsa -b 4096 -f cis_pg_key -N ""

terraform init
terraform apply -auto-approve

# Lấy Public IP máy Scanner và sao chép mã nguồn + khóa SSH lên Scanner
SCANNER_IP=$(terraform output -raw scanner_public_ip)
scp -i cis_pg_key cis_pg_key ubuntu@${SCANNER_IP}:~/.ssh/cis_pg_key
scp -i cis_pg_key -r ../2-configuration ../3-cis-pg-scan ubuntu@${SCANNER_IP}:~/
ssh -i cis_pg_key ubuntu@${SCANNER_IP}
```

### Bước 2: Chuẩn bị môi trường trên máy Scanner (`10.0.1.100`)
```bash
sudo apt update && sudo apt install -y ansible
chmod 600 ~/.ssh/cis_pg_key
chmod +x ~/3-cis-pg-scan/master_cis_scan.sh ~/3-cis-pg-scan/scripts/*.sh ~/3-cis-pg-scan/utils/*.sh

# Tạo file biến mật khẩu từ file mẫu (nếu chưa có)
cd ~/2-configuration
[ -f group_vars/all/secrets.yml ] || cp group_vars/all/secrets.yml.example group_vars/all/secrets.yml
```

### Bước 3: Thiết lập cụm PostgreSQL 16 & TLS Replication (Ansible)
```bash
cd ~/2-configuration
ansible-playbook playbooks/01_setup_postgres_cluster.yml
```

### Bước 4: Thực nghiệm Case 1 — Baseline Audit (Phát hiện lỗi)
```bash
# Giả lập đầy đủ các sai lệch cấu hình ban đầu
cd ~/2-configuration
ansible-playbook playbooks/02_inject_baseline_misconfig.yml

# Chạy công cụ quét tổng hợp 26 tiêu chí trên Primary
cd ../3-cis-pg-scan
bash master_cis_scan.sh 10.0.10.50
```

### Bước 5: Thực nghiệm Case 2 — Automated Remediation (Vá lỗi & Tái kiểm định)
```bash
cd ~/2-configuration

# Xem trước thay đổi ở tầng file/quyền/dịch vụ (Dry-run)
# Lưu ý: các tác vụ chạy SQL/ALTER SYSTEM qua module shell sẽ được bỏ qua trong --check mode
# nên bước cuối sẽ hiển thị "skipped in check mode" và kết thúc với failed=0.
ansible-playbook playbooks/03_remediate_cis_hardening.yml --check --diff

# Thực thi vá lỗi có kiểm soát (backup .bak, kiểm tra cú pháp pg_hba_file_rules & pg_file_settings, giữ TLS Replication)
ansible-playbook playbooks/03_remediate_cis_hardening.yml

# Tái kiểm định trên cả Primary và Standby
cd ../3-cis-pg-scan
bash master_cis_scan.sh 10.0.10.50
bash master_cis_scan.sh 10.0.20.50

# (Tuỳ chọn) Chạy kiểm tra riêng từng module, ví dụ Module 3 trên Primary/Standby:
TARGET_IP=10.0.10.50 bash scripts/check_network_auth.sh
TARGET_IP=10.0.20.50 bash scripts/check_network_auth.sh
```
Kết quả chi tiết gồm 7 cột (`Target_IP, Control_ID, Control_Title, Profile_Level, Status, Actual_Value, Finding`) được lưu tự động tại `3-cis-pg-scan/reports/*.csv` trên máy Scanner.

### Bước 6: Tải báo cáo CSV về máy cá nhân & mở bằng Excel
Tại máy tính cá nhân (Admin Laptop), chạy một trong hai lệnh sau tại thư mục gốc `NT542-Group7-Project`:
```bash
# Trên Git Bash / WSL / macOS / Linux:
bash fetch_reports.sh <SCANNER_PUBLIC_IP>

# Hoặc trên Windows CMD/PowerShell:
.\fetch_reports.bat <SCANNER_PUBLIC_IP>
```

