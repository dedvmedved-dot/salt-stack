terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.75.0"
    }
  }
}

provider "proxmox" {
  endpoint = "https://192.168.0.200:8006"
  insecure = true
  username = "root@pam"
  password = "!QAZxsw2123"
}

locals {
  vms = {
    master  = { name = "salt-master",  id = 200, mem = 2048, cpu = 2 }
    minion1 = { name = "salt-minion1", id = 201, mem = 1024, cpu = 1 }
    minion2 = { name = "salt-minion2", id = 202, mem = 1024, cpu = 1 }
    minion3 = { name = "salt-minion3", id = 203, mem = 1024, cpu = 1 }
  }
}

# Cloud-init файл для каждой ВМ
resource "proxmox_virtual_environment_file" "cloud_init" {
  for_each      = local.vms
  content_type  = "snippets"
  datastore_id  = "local"
  node_name     = "px"

  source_raw {
    data = jsonencode({
      hostname = each.value.name
      users = [{
        name                = "ubuntu"
        sudo                = "ALL=(ALL) NOPASSWD:ALL"
        shell               = "/bin/bash"
        lock_passwd         = false
        ssh_authorized_keys = [file("~/.ssh/id_rsa.pub")]
      }]
      ssh_pwauth   = false
      disable_root = true
      packages     = ["qemu-guest-agent"]
      runcmd       = ["systemctl start qemu-guest-agent", "systemctl enable qemu-guest-agent"]
    })
    file_name = "cloud-init-${each.value.name}.yaml"
  }
}

# Виртуальная машина
resource "proxmox_virtual_environment_vm" "vm" {
  for_each  = local.vms
  name      = each.value.name
  node_name = "px"
  vm_id     = each.value.id
  on_boot   = true
  started   = true
  agent {
    enabled = true
  }

  cpu {
    cores = each.value.cpu
  }

  memory {
    dedicated = each.value.mem
  }

  disk {
    datastore_id = "local-lvm"
    file_format  = "raw"
    interface    = "scsi0"
    size         = 10
  }

  network_device {
    bridge = "vmbr0"
  }

  # Cloud-init вместо ISO
  initialization {
    datastore_id = "local-lvm"
    interface    = "ide2"

    ip_config {
      ipv4 {
        address = "dhcp"
      }
    }

    user_data_file_id = proxmox_virtual_environment_file.cloud_init[each.key].id
  }
}
