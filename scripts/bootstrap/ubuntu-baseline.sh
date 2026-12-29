#!/bin/bash
# Sets up an Ubuntu 22.04 server for the lab

set -e
export DEBIAN_FRONTEND=noninteractive

ROLE="${1:-${ROLE:-base}}"
case "$ROLE" in
    base|control) echo "Role: $ROLE" ;;
    *) echo "Unknown role: $ROLE (use base or control)"; exit 1 ;;
esac

# ---------- Common block: every server ----------

echo "Updating packages..."
apt-get update
apt-get -y upgrade

echo "Setting time zone to UTC..."
timedatectl set-timezone UTC

echo "Installing time sync and base tools..."
apt-get install -y chrony git curl unzip jq python3-venv ca-certificates gnupg unattended-upgrades software-properties-common
systemctl enable --now chrony

echo "Turning on automatic security updates..."
cat > /etc/apt/apt.conf.d/20auto-upgrades <<EOF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

# ---------- Control block: machine that runs Ansible and builds images ----------

if [ "$ROLE" = "control" ]; then
    ADMIN_USER=$(getent passwd 1000 | cut -d: -f1)

    echo "Installing Ansible..."
    add-apt-repository -y ppa:ansible/ansible
    apt-get install -y ansible

    echo "Installing Docker..."
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" > /etc/apt/sources.list.d/docker.list
    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    systemctl enable --now docker
    usermod -aG docker "$ADMIN_USER"

    echo "Installing Azure CLI..."
    curl -sL https://aka.ms/InstallAzureCLIDeb | bash

    echo "Creating the Ansible SSH key..."
    ADMIN_HOME=$(getent passwd "$ADMIN_USER" | cut -d: -f6)
    if [ ! -f "$ADMIN_HOME/.ssh/ansible_lab" ]; then
        sudo -u "$ADMIN_USER" ssh-keygen -t ed25519 -N "" -C "ansible@$(hostname)" -f "$ADMIN_HOME/.ssh/ansible_lab"
    fi
fi

echo "Baseline done for role: $ROLE"
if [ -f /var/run/reboot-required ]; then
    echo "Rebooting in 1 minute to finish updates (cancel with: sudo shutdown -c)"
    shutdown -r +1
fi
