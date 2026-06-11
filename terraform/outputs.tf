output "vm_names" {
  value = { for k, v in proxmox_virtual_environment_vm.vm : k => v.name }
}
