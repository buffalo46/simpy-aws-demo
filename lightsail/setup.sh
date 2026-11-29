#!/bin/bash
# Create the Lightsail instance for Pattern 2, attach a static IP, open the ports,
# turn on daily snapshots, and point GitHub Actions at it. Run once.
# Usage: bash lightsail/setup.sh [bundle-id]
#   bundle-id: Lightsail plan. Default: the cheapest Linux plan with 2 GB RAM.
#     See all plans: aws lightsail get-bundles --profile demo --region us-east-1
# Needs: aws CLI logged in (aws login --profile demo), gh logged in as the repo owner,
#   and a Lightsail SSH key pair in the account (default name below), private key at
#   ~/.ssh/<key name>.pem (or set LIGHTSAIL_KEY_PATH).
set -euo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1 # Git Bash: keep paths as-is

NAME=simpy-aws-demo
REGION=us-east-1
ZONE=${LIGHTSAIL_ZONE:-us-east-1a}
PROFILE=${AWS_PROFILE:-demo}
BLUEPRINT=${LIGHTSAIL_BLUEPRINT:-ubuntu_24_04}
KEY_NAME=${LIGHTSAIL_KEY_NAME:-simpy-aws-demo}
KEY_PATH=${LIGHTSAIL_KEY_PATH:-$HOME/.ssh/$KEY_NAME.pem}
SNAPSHOT_TIME=06:00 # UTC, daily automatic snapshot (Lightsail keeps the last 7)

if command -v aws >/dev/null; then AWS_BIN=aws
elif command -v aws.cmd >/dev/null; then AWS_BIN=aws.cmd
else AWS_BIN="$HOME/.local/bin/aws.cmd"; fi
awsc() { "$AWS_BIN" --profile "$PROFILE" --region "$REGION" "$@" | tr -d '\r'; }

echo "== Checks"
awsc sts get-caller-identity --query Account --output text >/dev/null ||
  { echo "AWS login expired: run  aws login --profile $PROFILE"; exit 1; }
awsc lightsail get-instance --instance-name "$NAME" --query instance.name --output text >/dev/null 2>&1 &&
  { echo "Instance $NAME already exists; delete it first (bash lightsail/down.sh) or reuse it"; exit 1; }
awsc lightsail get-key-pair --key-pair-name "$KEY_NAME" --query keyPair.name --output text >/dev/null 2>&1 ||
  { echo "No Lightsail key pair '$KEY_NAME'. Create one in the Lightsail console (Account > SSH Keys),"
    echo "save the private key as $KEY_PATH, and set LIGHTSAIL_KEY_NAME if the name differs."; exit 1; }
[ -f "$KEY_PATH" ] || { echo "Private key not found at $KEY_PATH (set LIGHTSAIL_KEY_PATH)"; exit 1; }

# Plans: id, price, RAM, active. Plain ids like small_3_0 are Linux with IPv4 (skips *_win_*, *_ipv6_*).
if [ -n "${1:-}" ]; then BUNDLE=$1
else
  BUNDLE=$(awsc lightsail get-bundles --query 'bundles[].[bundleId,price,ramSizeInGb,isActive]' --output text |
    awk '$4=="True" && $3+0==2 && $1 ~ /^[a-z0-9]+_[0-9]+_[0-9]+$/ {print $2, $1}' | sort -n | head -1 | cut -d' ' -f2)
  [ -n "$BUNDLE" ] || { echo "No 2 GB Linux plan found; pass a bundle id"; exit 1; }
fi
price=$(awsc lightsail get-bundles --query "bundles[?bundleId=='$BUNDLE'].price" --output text)
echo "Plan: $BUNDLE (\$$price/month)"

echo "== Instance (a few minutes)"
awsc lightsail create-instances --instance-names "$NAME" --availability-zone "$ZONE" \
  --blueprint-id "$BLUEPRINT" --bundle-id "$BUNDLE" --key-pair-name "$KEY_NAME" \
  --user-data file://lightsail/user-data.sh \
  --add-ons "addOnType=AutoSnapshot,autoSnapshotAddOnRequest={snapshotTimeOfDay=$SNAPSHOT_TIME}" >/dev/null

echo "== Static IP"
awsc lightsail allocate-static-ip --static-ip-name "$NAME-ip" >/dev/null
awsc lightsail attach-static-ip --static-ip-name "$NAME-ip" --instance-name "$NAME" >/dev/null
static_ip=$(awsc lightsail get-static-ip --static-ip-name "$NAME-ip" --query staticIp.ipAddress --output text)
site="$static_ip.sslip.io"
echo "IP: $static_ip, site: https://$site"

# 22 is open to all IPs because GitHub's runners deploy over SSH from changing addresses.
# user-data.sh allows key login only. The site itself is behind Caddy's password login.
echo "== Firewall: 80, 443 and 22 (SSH keys only)"
awsc lightsail put-instance-public-ports --instance-name "$NAME" --port-infos \
  fromPort=80,toPort=80,protocol=tcp fromPort=443,toPort=443,protocol=tcp fromPort=22,toPort=22,protocol=tcp >/dev/null

echo "== Waiting for SSH and Docker (first boot installs Docker)"
ssh_ok() { ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -i "$KEY_PATH" \
  "ubuntu@$static_ip" 'docker --version && docker compose version'; }
for _ in $(seq 60); do ssh_ok >/dev/null 2>&1 && break; sleep 10; done
ssh_ok || { echo "Not ready yet; wait a minute and run setup's last steps by hand (see lightsail/README.md)."; exit 1; }

echo "== GitHub repo variables"
gh variable set LIGHTSAIL_HOST --body "$static_ip"
gh variable set LIGHTSAIL_SITE_NAME --body "$site"

echo
echo "Next, once per repo (Settings > Secrets and variables > Actions), if not set yet:"
echo "  gh secret set LIGHTSAIL_SSH_KEY < \"$KEY_PATH\""
echo "  gh secret set LIGHTSAIL_AUTH_HASH   # paste the bcrypt hash of the site password (see lightsail/README.md)"
echo "Then deploy: gh workflow run CD-Lightsail --ref main"
echo "Site: https://$site  (user: demo)"
