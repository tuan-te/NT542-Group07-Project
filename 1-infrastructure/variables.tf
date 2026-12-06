variable "aws_region" {
  description = "AWS Region trien khai ha tang"
  type        = string
  default     = "us-east-1"
}

variable "vpc_cidr" {
  description = "Dai dia chi mang VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR cho Public Subnet (Scanner)"
  type        = string
  default     = "10.0.1.0/24"
}

variable "private_subnet_1_cidr" {
  description = "CIDR cho Private Subnet 1 (Primary DB)"
  type        = string
  default     = "10.0.10.0/24"
}

variable "private_subnet_2_cidr" {
  description = "CIDR cho Private Subnet 2 (Standby DB)"
  type        = string
  default     = "10.0.20.0/24"
}

variable "instance_type" {
  description = "Loai EC2 instance"
  type        = string
  default     = "t3.micro"
}

variable "scanner_private_ip" {
  description = "IP noi bo tinh cua Bastion / Audit Scanner"
  type        = string
  default     = "10.0.1.100"
}

variable "primary_private_ip" {
  description = "IP noi bo tinh cua PostgreSQL Primary"
  type        = string
  default     = "10.0.10.50"
}

variable "standby_private_ip" {
  description = "IP noi bo tinh cua PostgreSQL Standby"
  type        = string
  default     = "10.0.20.50"
}
