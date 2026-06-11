# SaltStack — Управление конфигурацией Nginx и iptables

## Содержание

1. [Цель проекта](#1-цель-проекта)
2. [Архитектура решения](#2-архитектура-решения)
3. [Технологический стек](#3-технологический-стек)
4. [Развёртывание Salt](#4-развёртывание-salt)
5. [Состояния Salt (nginx + iptables)](#5-состояния-salt-nginx--iptables)
6. [Процесс выполнения](#6-процесс-выполнения)
7. [Проблема Cloud-Init и Guest Agent](#7-проблема-cloud-init-и-guest-agent)
8. [Пройденные трудности](#8-пройденные-трудности)
9. [Проверка работы](#9-проверка-работы)
10. [Структура проекта и описание файлов](#10-структура-проекта-и-описание-файлов)

---

## 1. Цель проекта

Настроить централизованное управление конфигурацией серверов через **SaltStack**.

**Задачи:**
- Развернуть Salt master
- Установить Salt minion на каждый сервер проекта
- Настроить управление Nginx и iptables через Salt states

---

## 2. Архитектура решения

##Схема: Архитектура SaltStack
![Архитектура SaltStack](screenshots/Architecture.svg)

**Salt Master** — центральный сервер управления. Хранит состояния (states) в `/srv/salt/` и управляет ключами minions.

**Salt Minions** — агенты на управляемых серверах. Получают команды от master через ZeroMQ (порты 4505/4506) и выполняют их.

**Salt States** — декларативное описание желаемого состояния системы. Состоят из SLS-файлов на YAML.

---

## 3. Технологический стек

##Схема: Технологический стек
![Технологический стек](screenshots/TechStack.svg)

| Технология | Версия | Роль |
|-----------|--------|------|
| SaltStack | 3004.1 | Управление конфигурацией |
| Proxmox VE | 9.2 | Гипервизор |
| Terraform | 1.10 | Создание ВМ |
| Ansible | - | Установка Salt |
| Nginx | 1.18 | Веб-сервер |
| iptables | - | Фаервол |

---

## 4. Развёртывание Salt

**1. Создание ВМ в Proxmox:**
```bash
qm create 200 --name salt-master --memory 2048 --cores 2 --net0 virtio,bridge=vmbr0
qm importdisk 200 ubuntu-2204-cloudimg.qcow2 local-lvm
qm set 200 --scsi0 local-lvm:vm-200-disk-0 --boot order=scsi0
qm set 200 --ide2 local-lvm:cloudinit --ciuser ubuntu --sshkey ~/.ssh/authorized_keys --ipconfig0 ip=dhcp
```

**2. Установка Salt через Ansible:**
```yaml
- name: Установка Salt
  apt:
    name: salt-master,salt-minion
    state: present
```

**3. Настройка minions:**
```bash
echo "master: 192.168.0.120" >> /etc/salt/minion
systemctl restart salt-minion
```

**4. Принятие ключей:**
```bash
salt-key -A -y
salt '*' test.ping  # True от всех minions
```

---

## 5. Состояния Salt (nginx + iptables)

**`top.sls`** — главный файл, определяет цели:
```yaml
base:
  '*':
    - nginx
    - iptables
```

**`nginx/init.sls`** — установка и запуск Nginx:
```yaml
nginx:
  pkg.installed:
    - name: nginx
  service.running:
    - name: nginx
    - enable: True
    - require:
      - pkg: nginx
```

**`iptables/init.sls`** — настройка фаервола:
```yaml
iptables-persistent:
  pkg.installed

allow_http:
  iptables.append:
    - table: filter
    - chain: INPUT
    - protocol: tcp
    - dport: 80
    - jump: ACCEPT

allow_ssh:
  iptables.append:
    - table: filter
    - chain: INPUT
    - protocol: tcp
    - dport: 22
    - jump: ACCEPT
```

---

## 6. Процесс выполнения

##Схема: Процесс выполнения state.apply
![Процесс выполнения](screenshots/ExecutionFlow.svg)

1. Команда `salt '*' state.apply` на master
2. Master читает `top.sls`, определяет цели и состояния
3. Отправляет команды minions через ZeroMQ
4. Каждый minion выполняет `nginx/init.sls`
5. Каждый minion выполняет `iptables/init.sls`
6. Результаты возвращаются master

---

## 7. Проблема Cloud-Init и Guest Agent

##Схема: Проблема Cloud-Init
![Проблема Cloud-Init](screenshots/CloudInitProblem.svg)

### Почему не работал Cloud-Init через Terraform

**Проблема:** Terraform провайдер `bpg/proxmox` использует `content_type = "snippets"` с `datastore_id = "local"`. Но хранилище `local` типа `dir` не поддерживает snippets — только `backup, import, iso, vztmpl`.

**Ошибка:**
```
Warning: the datastore "local" does not support content type "snippets"
Error: failed to read file from "local:snippets/cloud-init-*.yaml"
```

### Почему не работал Guest Agent

`qemu-guest-agent` не был установлен в cloud image Ubuntu. Cloud-init конфигурация не включала пакет `qemu-guest-agent` в список установки. Без guest-agent Proxmox не может получить IP-адрес ВМ через API.

### Решения

**Способ 1: Proxmox CLI (использован в проекте)**
```bash
qm set 200 --ide2 local-lvm:cloudinit
qm set 200 --ciuser ubuntu --sshkey ~/.ssh/authorized_keys --ipconfig0 ip=dhcp
```
Cloud-init диск создаётся на `local-lvm`, который поддерживает этот тип. Работает всегда.

**Способ 2: Добавить snippets storage**
```bash
pvesm add dir snippets --path /var/lib/vz/snippets --content snippets
```
После этого Terraform может использовать `datastore_id = "snippets"`.

**Способ 3: Установить guest-agent через cloud-init**
```yaml
#cloud-config
packages:
  - qemu-guest-agent
runcmd:
  - systemctl start qemu-guest-agent
```

---

## 8. Пройденные трудности

##Схема: Трудности и решения
![Трудности](screenshots/Challenges.svg)

| Проблема | Причина | Решение |
|----------|---------|---------|
| KVM сеть не работает | dnsmasq падает | Перешли на Proxmox |
| Cloud-init через Terraform | snippets не поддерживаются | Proxmox CLI |
| SSH host key меняется | Перезагрузка ВМ | Ansible + StrictHostKeyChecking=no |
| Salt minion ищет 'salt' | DNS не резолвит | Перезапуск после конфигурации |
| Guest Agent не работает | Не установлен в ОС | apt install qemu-guest-agent |

---

## 9. Проверка работы

```
=== Salt ping ===
salt-minion1: True
salt-minion2: True
salt-minion3: True

=== Nginx (curl) ===
192.168.0.121: <!DOCTYPE html>...
192.168.0.122: <!DOCTYPE html>...
192.168.0.123: <!DOCTYPE html>...

=== iptables ===
ACCEPT  tcp dpt:80
ACCEPT  tcp dpt:22
```

---

## 10. Структура проекта и описание файлов

```
salt-stack/
├── terraform/
│   └── main.tf              # Создание ВМ в Proxmox
├── ansible/
│   ├── inventory.ini        # Список серверов
│   └── playbooks/
├── salt/
│   ├── top.sls              # Главный файл состояний
│   ├── nginx/
│   │   └── init.sls         # Установка и запуск Nginx
│   └── iptables/
│       └── init.sls         # Настройка фаервола
├── screenshots/             # Схемы и скриншоты
└── README.md               # Документация
```

### Описание ключевых файлов

**`salt/top.sls`** — определяет, какие состояния применяются к каким minions. `'*'` означает все minions.

**`salt/nginx/init.sls`** — декларативно описывает: Nginx должен быть установлен и запущен. `require` гарантирует порядок выполнения.

**`salt/iptables/init.sls`** — добавляет правила iptables для портов 80 и 22. `iptables.append` добавляет правило без удаления существующих.

### Инструкция по запуску

```bash
# 1. Копирование состояний на master
scp -r salt/* ubuntu@192.168.0.120:/tmp/
ssh ubuntu@192.168.0.120 "sudo cp -r /tmp/* /srv/salt/"

# 2. Применение состояний
ssh ubuntu@192.168.0.120 "sudo salt '*' state.apply"

# 3. Проверка
curl http://192.168.0.121
ssh ubuntu@192.168.0.121 "sudo iptables -L -n"
```

