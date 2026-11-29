#!/bin/bash
# Delete the Lightsail instance and its static IP (Pattern 2). Offers a snapshot first,
# because the data lives on the instance disk.
# Usage: bash lightsail/down.sh
set -euo pipefail
export MSYS_NO_PATHCONV=1

NAME=simpy-aws-demo
REGION=us-east-1
PROFILE=${AWS_PROFILE:-demo}

if command -v aws >/dev/null; then AWS_BIN=aws
elif command -v aws.cmd >/dev/null; then AWS_BIN=aws.cmd
else AWS_BIN="$HOME/.local/bin/aws.cmd"; fi
awsc() { "$AWS_BIN" --profile "$PROFILE" --region "$REGION" "$@" | tr -d '\r'; }

read -r -p "Delete Lightsail instance $NAME and its static IP? Type 'delete' to confirm: " answer
[ "$answer" = delete ] || { echo "Cancelled."; exit 1; }

read -r -p "Take a snapshot first (kept, about \$0.05/GB-month until you delete it)? [y/N] " snap
if [ "$snap" = y ]; then
  snapshot="$NAME-$(date +%Y%m%d-%H%M)"
  awsc lightsail create-instance-snapshot --instance-name "$NAME" --instance-snapshot-name "$snapshot" >/dev/null
  echo "Snapshot $snapshot started; waiting for it to finish..."
  for _ in $(seq 90); do
    state=$(awsc lightsail get-instance-snapshot --instance-snapshot-name "$snapshot" --query instanceSnapshot.state --output text)
    [ "$state" = available ] && break
    sleep 10
  done
  [ "$state" = available ] || { echo "Snapshot not finished; instance not deleted. Run again later."; exit 1; }
fi

# --force-delete-add-ons also removes the daily automatic snapshots (manual ones stay).
awsc lightsail delete-instance --instance-name "$NAME" --force-delete-add-ons >/dev/null
awsc lightsail release-static-ip --static-ip-name "$NAME-ip" >/dev/null
# No LIGHTSAIL_HOST means the automatic CD-Lightsail run is skipped until the next setup.sh.
gh variable delete LIGHTSAIL_HOST >/dev/null 2>&1 || true
gh variable delete LIGHTSAIL_SITE_NAME >/dev/null 2>&1 || true
echo "Down: instance and static IP deleted. Run  bash lightsail/setup.sh  to bring it back (new IP)."
