output "region" {
  value = var.region
}

output "profile" {
  description = "AWS CLI profile in use (empty when the default credential chain is used)."
  value       = var.aws_profile != null ? var.aws_profile : ""
}

output "ssm_role_name" {
  description = "Name of the IAM role attached to the instances for SSM (carries the name prefix)."
  value       = aws_iam_role.ssm.name
}

output "ol9_instance_id" {
  description = "Instance ID of the Oracle Linux 9 VM."
  value       = one(aws_instance.lab_ol9[*].id)
}

output "ol9_public_ip" {
  description = "Public IP of the OL9 VM (null while it is stopped or deleted)."
  value       = one(aws_instance.lab_ol9[*].public_ip)
}

output "ol9_private_ip" {
  description = "Private IP of the OL9 VM (same subnet; use it for SSH between the VMs)."
  value       = one(aws_instance.lab_ol9[*].private_ip)
}

output "ol9_ssm_command" {
  description = "Open a shell on the OL9 VM via SSM Session Manager (needs the session-manager-plugin installed)."
  value       = var.ol9_enabled ? "aws ${var.aws_profile != null ? "--profile ${var.aws_profile} " : ""}ssm start-session --region ${var.region} --target ${one(aws_instance.lab_ol9[*].id)}" : null
}

output "ol8_instance_id" {
  description = "Instance ID of the Oracle Linux 8 VM."
  value       = one(aws_instance.lab_ol8[*].id)
}

output "ol8_public_ip" {
  description = "Public IP of the OL8 VM (null while it is stopped or deleted)."
  value       = one(aws_instance.lab_ol8[*].public_ip)
}

output "ol8_private_ip" {
  description = "Private IP of the OL8 VM (same subnet; use it for SSH between the VMs)."
  value       = one(aws_instance.lab_ol8[*].private_ip)
}

output "ol8_ssm_command" {
  description = "Open a shell on the OL8 VM via SSM Session Manager (needs the session-manager-plugin installed)."
  value       = var.ol8_enabled ? "aws ${var.aws_profile != null ? "--profile ${var.aws_profile} " : ""}ssm start-session --region ${var.region} --target ${one(aws_instance.lab_ol8[*].id)}" : null
}
