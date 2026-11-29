#!/bin/bash
# First boot on a Lightsail instance (user data): install Docker and prepare /opt/app.
# Runs as root. The app itself is deployed later by .github/workflows/cd-lightsail.yml over SSH.
set -euo pipefail

# SSH (port 22) is open to all IPs so GitHub Actions can deploy: keys only, no passwords, no root.
cat > /etc/ssh/sshd_config.d/90-hardening.conf <<'CONF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
CONF
systemctl restart ssh

# Docker Engine + Compose plugin (official convenience script).
curl -fsSL https://get.docker.com | sh
systemctl enable --now docker

# The ubuntu user runs the deploys.
usermod -aG docker ubuntu
mkdir -p /opt/app
chown ubuntu:ubuntu /opt/app

docker --version
docker compose version
