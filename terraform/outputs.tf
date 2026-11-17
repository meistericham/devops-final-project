output "vpc_id" {
  value = aws_vpc.main.id
}

output "public_subnet_id" {
  value = aws_subnet.public.id
}

output "private_subnet_id" {
  value = aws_subnet.private.id
}

output "web_public_ip" {
  description = "Elastic IP — point web.<domain> here."
  value       = aws_eip.web.public_ip
}

output "instance_ids" {
  value = { for k, i in aws_instance.this : k => i.id }
}

output "instance_private_ips" {
  value = { for k, i in aws_instance.this : k => i.private_ip }
}

output "ecr_repository_url" {
  value = aws_ecr_repository.app.repository_url
}

output "ecr_repository_name" {
  value = aws_ecr_repository.app.name
}

output "ssm_controller_command" {
  description = "Run Ansible on the controller through SSM — no SSH, no key pair."
  value       = "aws ssm start-session --target ${aws_instance.this["controller"].id}"
}
