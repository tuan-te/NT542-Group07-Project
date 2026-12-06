output "scanner_public_ip" {
  description = "Public IP cua may Bastion / Audit Scanner"
  value       = aws_instance.scanner.public_ip
}

output "primary_private_ip" {
  description = "Private IP cua may PostgreSQL Primary"
  value       = aws_instance.primary.private_ip
}

output "standby_private_ip" {
  description = "Private IP cua may PostgreSQL Standby"
  value       = aws_instance.standby.private_ip
}
