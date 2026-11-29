#!/bin/bash
# Create the Lightsail instance for Pattern 2, attach a static IP, open the ports,
# and point GitHub Actions at it. Run once.
# Usage: bash lightsail/setup.sh [bundle-id] [allowed-ssh-ip]
#   bundle-id: Lightsail bundle; default small_3_0 ($20/mo, 2 vCPU, 4 GB RAM).
#     $5: nano_3_0 (1 vCPU, 1 GB), $10: micro_3_0 (1 vCPU, 2 GB), $40: medium_3_0 (2 vCPU, 8 GB).
#     Check what exists: aws lightsail get-bundles --profile demo --region us-east-1
#   allowed-ssh-ip: default is this machine's public IP (port 22 only from there).
# Needs: aws CLI logged in (aws login --profile demo), gh logged in as the repo owner,
#   and a Lightsail SSH key pair already in the account (default key below).
set -euo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1 # Git Bash: keep paths as-is

NAME=simpy-aws-demo
REGION=us-east-1
ZONE=${LIGHTSAIL_ZONE:-us-east-1a}
PROFILE=${AWS_PROFILE:-demo}
BLUEPRINT=${LIGHTSAIL_BLUEPRINT:-ubuntu_24_04}
BUNDLE=${1:-small_3_0}
KEY_NAME=${LIGHTSAIL_KEY_NAME:-simpy-aws-demo}

if command -v aws >/dev/null; then AWS_BIN=aws
elif command -v aws.cmd >/dev/null; then AWS_BIN=aws.cmd
else AWS_BIN="$HOME/.local/bin/aws.cmd"; fi
awsc() { "$AWS_BIN" --profile "$PROFILE" --region "$REGION" "$@" | tr -d '\r'; }

echo "== Checks"
awsc sts get-caller-identity --query Account --output text >/dev/null ||
  { echo "AWS login expired: run  aws login --profile $PROFILE"; exit 1; }
awsc lightsail get-instance --instance-name "$NAME" --query instance.name --output text >/dev/null 2>&1 &&
  { echo "Instance $NAME already exists; delete it first or reuse it (skip this script)"; exit 1; }
awsc lightsail get-key-pair --key-pair-name "$KEY_NAME" --query keyPair.name --output text >/dev/null 2>&1 ||
  { echo "No Lightsail key pair '$KEY_NAME'. Create one in the Lightsail console (Account > SSH Keys),"
    echo "download the private key, and set LIGHTSAIL_KEY_NAME if it differs."
    echo "Then add the private key as the GitHub secret LIGHTSAIL_SSH_KEY."; exit 1; }
ip=${2:-$(curl -fsS https://checkip.amazonaws.com | tr -d '\r\n')}
echo "Bundle: $BUNDLE, SSH allowed from: $ip"

echo "== Instance (a few minutes)"
awsc lightsail create-instances --instance-names "$NAME" --availability-zone "$ZONE" \
  --blueprint-id "$BLUEPRINT" --bundle-id "$BUNDLE" --key-pair-name "$KEY_NAME" \
  --user-data file://lightsail/user-data.sh >/dev/null

echo "== Static IP"
awsc lightsail allocate-static-ip --static-ip-name "$NAME-ip" >/dev/null
awsc lightsail attach-static-ip --static-ip-name "$NAME-ip" --instance-name "$NAME" >/dev/null
static_ip=$(awsc lightsail get-static-ip --static-ip-name "$NAME-ip" --query staticIp.ipAddress --output text)
site="$static_ip.sslip.io"
echo "IP: $static_ip, site: https://$site"

echo "== Firewall: 80 and 443 open, 22 only from $ip"
awsc lightsail put-instance-public-ports --instance-name "$NAME" --port-infos \
  "[{\"fromPort\":80,\"toPort\":80,\"protocol\":\"tcp\"},{\"fromPort\":443,\"toPort\":443,\"protocol\":\"tcp\"},{\"fromPort\":22,\"toPort\":22,\"protocol\":\"tcp\",\"cidrs\":[\"$ip/32\"]}]" >/dev/null

echo "== Waiting for SSH"
for _ in $(seq 60); do
  if ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 -i "${LIGHTSAIL_KEY_PATH:-$HOME/.ssh/$KEY_NAME.pem}" \
      "ubuntu@$static_ip" 'docker --version' >/dev/null 2>&1; then break; fi
  sleep 10
done
ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -i "${LIGHTSAIL_KEY_PATH:-$HOME/.ssh/$KEY_NAME.pem}" \
  "ubuntu@$static_ip" 'docker --version && docker compose version' ||
  { echo "SSH not up yet; wait a minute and retry the ssh command above (Docker installs on first boot)."; exit 1; }

echo "== GitHub repo variables and secrets"
gh variable set LIGHTSAIL_HOST --body "$static_ip"
gh variable set LIGHTSAIL_SITE_NAME --body "$site"
echo "Now set these two secrets (Actions > Settings > Secrets and variables > Actions):"
echo "  LIGHTSAIL_SSH_KEY: the private key matching '$KEY_NAME' (the .pem file contents)"
echo "  LIGHTSAIL_AUTH_HASH: bcrypt hash of the site password, e.g.:"
echo "    python -m uv run --with bcrypt python -c \"import bcrypt,getpass;print(bcrypt.hashpw(getpass.getpass().encode(),bcrypt.gensalt()).decode())\""
echo "Then deploy: gh workflow run CD-Lightsail --ref main"

echo
echo "Up: https://$site  (user: demo, after the first deploy)"
