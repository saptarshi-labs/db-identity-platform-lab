output "vm_names" {
  description = "VM name for each VM"
  value       = { for k, m in module.vm : k => m.vm_name }
}

output "private_ips" {
  description = "Private IP for each VM"
  value       = { for k, m in module.vm : k => m.private_ip }
}

output "public_ips" {
  description = "Public IP for each VM that has one"
  value       = { for k, m in module.vm : k => m.public_ip if m.public_ip != null }
}

output "ssh_commands" {
  description = "SSH command for each VM that has a public IP"
  value = {
    for k, m in module.vm :
    k => "ssh -i ${trimsuffix(var.ssh_public_key_path, ".pub")} ${var.admin_username}@${m.public_ip}"
    if m.public_ip != null
  }
}
