terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# 1. Khóa SSH
resource "aws_key_pair" "deployer" {
  key_name   = "cis-pg-key"
  public_key = file("${path.module}/cis_pg_key.pub")
}

# 2. VPC & Internet Gateway
resource "aws_vpc" "cis_vpc" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags = { Name = "NT542-CIS-VPC" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.cis_vpc.id
  tags   = { Name = "NT542-IGW" }
}

# 3. Subnets (1 Public, 2 Private trên 2 AZs)
resource "aws_subnet" "public_subnet" {
  vpc_id                  = aws_vpc.cis_vpc.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = true
  tags = { Name = "Public-Subnet-Scanner" }
}

resource "aws_subnet" "private_subnet_1" {
  vpc_id            = aws_vpc.cis_vpc.id
  cidr_block        = "10.0.10.0/24"
  availability_zone = "us-east-1a"
  tags = { Name = "Private-Subnet-Primary" }
}

resource "aws_subnet" "private_subnet_2" {
  vpc_id            = aws_vpc.cis_vpc.id
  cidr_block        = "10.0.20.0/24"
  availability_zone = "us-east-1b"
  tags = { Name = "Private-Subnet-Standby" }
}

# 4. NAT Gateway (để DB tải gói apt an toàn từ trong Private Subnet)
resource "aws_eip" "nat_eip" {
  domain = "vpc"
}

resource "aws_nat_gateway" "nat_gw" {
  allocation_id = aws_eip.nat_eip.id
  subnet_id     = aws_subnet.public_subnet.id
  tags          = { Name = "NT542-NAT-GW" }
}

# 5. Route Tables
resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.cis_vpc.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }
  tags = { Name = "Public-RouteTable" }
}

resource "aws_route_table_association" "public_assoc" {
  subnet_id      = aws_subnet.public_subnet.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_route_table" "private_rt" {
  vpc_id = aws_vpc.cis_vpc.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat_gw.id
  }
  tags = { Name = "Private-RouteTable" }
}

resource "aws_route_table_association" "private_assoc_1" {
  subnet_id      = aws_subnet.private_subnet_1.id
  route_table_id = aws_route_table.private_rt.id
}

resource "aws_route_table_association" "private_assoc_2" {
  subnet_id      = aws_subnet.private_subnet_2.id
  route_table_id = aws_route_table.private_rt.id
}

# 6. Security Groups
resource "aws_security_group" "scanner_sg" {
  name        = "scanner-bastion-sg"
  description = "Cho phep SSH tu ben ngoai vao may Scanner"
  vpc_id      = aws_vpc.cis_vpc.id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "db_sg" {
  name        = "postgresql-cluster-sg"
  description = "Bao ve Database trong Private Subnet (Least Privilege)"
  vpc_id      = aws_vpc.cis_vpc.id

  ingress {
    description     = "SSH chi cho phep tu may Scanner"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.scanner_sg.id]
  }

  ingress {
    description     = "PostgreSQL truy van kiem dinh tu Scanner"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.scanner_sg.id]
  }

  ingress {
    description = "Streaming Replication noi bo giua Primary va Standby"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    self        = true
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# 7. AMI Ubuntu 24.04 LTS trên us-east-1
data "aws_ami" "ubuntu_24" {
  most_recent = true
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
  owners = ["099720109477"]
}

# 8. Khởi tạo 3 Máy Ảo EC2
resource "aws_instance" "scanner" {
  ami                    = data.aws_ami.ubuntu_24.id
  instance_type          = var.instance_type
  key_name               = aws_key_pair.deployer.key_name
  subnet_id              = aws_subnet.public_subnet.id
  private_ip             = var.scanner_private_ip
  vpc_security_group_ids = [aws_security_group.scanner_sg.id]
  tags = { Name = "EC2-ControlNode-Scanner" }
}

resource "aws_instance" "primary" {
  ami                    = data.aws_ami.ubuntu_24.id
  instance_type          = var.instance_type
  key_name               = aws_key_pair.deployer.key_name
  subnet_id              = aws_subnet.private_subnet_1.id
  private_ip             = var.primary_private_ip
  vpc_security_group_ids = [aws_security_group.db_sg.id]
  tags = { Name = "EC2-PostgreSQL-Primary" }
}

resource "aws_instance" "standby" {
  ami                    = data.aws_ami.ubuntu_24.id
  instance_type          = var.instance_type
  key_name               = aws_key_pair.deployer.key_name
  subnet_id              = aws_subnet.private_subnet_2.id
  private_ip             = var.standby_private_ip
  vpc_security_group_ids = [aws_security_group.db_sg.id]
  tags = { Name = "EC2-PostgreSQL-Standby" }
}

# End of main.tf (Outputs defined in outputs.tf)