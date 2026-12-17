output "public_ip" {
  value = aws_instance.lab.public_ip
}

output "instance_id" {
  value = aws_instance.lab.id
}

output "region" {
  value = var.region
}

output "profile" {
  description = "AWS CLI profile in use (empty when the default credential chain is used)."
  value       = var.aws_profile != null ? var.aws_profile : ""
}

output "ssm_command" {
  description = "Open a shell via SSM Session Manager (needs the session-manager-plugin installed)."
  value       = "aws ${var.aws_profile != null ? "--profile ${var.aws_profile} " : ""}ssm start-session --region ${var.region} --target ${aws_instance.lab.id}"
}

output "ssm_role_name" {
  description = "Name of the IAM role attached to the instance for SSM (carries the name prefix)."
  value       = aws_iam_role.ssm.name
}

output "ol8_instance_id" {
  description = "Instance ID of the Oracle Linux 8 VM."
  value       = aws_instance.lab_ol8.id
}

output "ol8_private_ip" {
  description = "Private IP of the OL8 VM, for SSH from the OL9 VM (same subnet)."
  value       = aws_instance.lab_ol8.private_ip
}

output "ol8_ssm_command" {
  description = "Open a shell on the OL8 VM via SSM Session Manager."
  value       = "aws ${var.aws_profile != null ? "--profile ${var.aws_profile} " : ""}ssm start-session --region ${var.region} --target ${aws_instance.lab_ol8.id}"
}
