# Pattern 2: Lightsail (primary)

The same app on one Lightsail instance instead of EC2. Same shape — Docker Compose
with caddy (HTTPS + password login), web, redis, worker — but simpler and cheaper:
no CloudFormation, no IAM roles, no SSM, no ECR. The image goes to GHCR (free for a
public repo) and deploys over SSH.

## Cost

| | |
| --- | --- |
| Lightsail instance, small_3_0 ($20/mo) | 2 vCPU, 4 GB RAM, 80 GB SSD, 4 TB transfer, static IP included |
| Lightsail instance, micro_3_0 ($10/mo) | 1 vCPU, 2 GB RAM, 60 GB SSD, 3 TB transfer, static IP included |
| GHCR | $0 (public repo) |
| GitHub Actions | $0 (public repo) |
| Snapshots (backup, optional) | ~$0.05/GB/month |
| **Total while up** | **$10–$20/month** |

Deleting the instance brings the cost to $0. Data (scenarios, layouts, results) lives
on the instance disk: deleting the instance deletes it, so take a snapshot first.

## How it differs from Pattern 1 (EC2)

| | Pattern 1: EC2 | Pattern 2: Lightsail |
| --- | --- | --- |
| Provisioning | CloudFormation (`infra/`) | `lightsail/setup.sh` (Lightsail API) |
| Image registry | ECR | GHCR |
| Deploy | SSM Run Command | SSH (`cd-lightsail.yml`) |
| Login password hash | SSM Parameter Store | GitHub secret `LIGHTSAIL_AUTH_HASH` |
| Admin shell | SSM Session Manager | SSH (port 22, your IP only) |
| Cost while up | ~$21/month | $10–$20/month |

## Bring it up

Needs: `aws` CLI logged in (`aws login --profile demo`), `gh` logged in as the repo owner,
and a Lightsail SSH key pair named `simpy-aws-demo` in the account (Lightsail console >
Account > SSH Keys; download the private key).

```bash
bash lightsail/setup.sh            # $20 plan (small_3_0); or: bash lightsail/setup.sh micro_3_0
```

`setup.sh` creates the instance (Ubuntu 24.04, Docker installed on first boot),
attaches a static IP, opens ports 80/443, restricts SSH to your current IP, waits for
SSH, and sets the repo variables `LIGHTSAIL_HOST` and `LIGHTSAIL_SITE_NAME`
(`<ip>.sslip.io`). Then set two secrets (repo > Settings > Secrets and variables >
Actions):

- `LIGHTSAIL_SSH_KEY`: the private key matching the Lightsail key pair (the `.pem` contents).
- `LIGHTSAIL_AUTH_HASH`: bcrypt hash of the site password:
  `python -m uv run --with bcrypt python -c "import bcrypt,getpass;print(bcrypt.hashpw(getpass.getpass().encode(),bcrypt.gensalt()).decode())"`

Then deploy: `gh workflow run CD-Lightsail --ref main` (or push to main and let CI
trigger it). Site: `https://<ip>.sslip.io`, user `demo`.

## Take it down

```bash
aws lightsail delete-instance --instance-name simpy-aws-demo --profile demo --region us-east-1
aws lightsail release-static-ip --static-ip-name simpy-aws-demo-ip --profile demo --region us-east-1
```

Take a snapshot first if the data matters:
`aws lightsail create-instance-snapshot --instance-name simpy-aws-demo --instance-snapshot-name simpy-aws-demo-<date> --profile demo --region us-east-1`.

## Files

| Path | What it is |
| --- | --- |
| `lightsail/setup.sh` | Create the instance, static IP, firewall; set repo variables |
| `lightsail/user-data.sh` | First-boot script: install Docker, prepare `/opt/app` |
| `lightsail/remote-deploy.sh` | Runs on the instance over SSH: pull image, write `.env`, `docker compose up -d` |
| `.github/workflows/cd-lightsail.yml` | CD: build, push to GHCR, deploy over SSH |
