# Pattern 2: Lightsail (primary)

The same Docker Compose stack as Pattern 1 (caddy, web, redis, worker) on one Lightsail
instance. Simpler and cheaper: no CloudFormation, IAM roles, SSM or ECR. The image goes to
GHCR and CD deploys over SSH.

Good fit for a few users and short runs: Lightsail plans run at full CPU in bursts and slow
down only if the CPU stays busy for long stretches.

## Cost

| Item | Cost / month |
| --- | --- |
| Instance, cheapest 2 GB Linux plan (static IP and 3 TB+ transfer included) | about $12 (`setup.sh` prints the exact price) |
| Daily automatic snapshots (last 7 kept, only changed blocks billed) | about $0.05 per GB stored |
| GHCR and GitHub Actions (public repo) | $0 |

`bash lightsail/down.sh` deletes everything, which brings the cost to $0 (apart from any
manual snapshot you choose to keep).

## Bring it up

Before the first run:

1. `aws login --profile demo`, and `gh` logged in as the repo owner.
2. In the Lightsail console (Account > SSH Keys), create a key pair named `simpy-aws-demo`
   and save the private key as `~/.ssh/simpy-aws-demo.pem`.

Then:

```bash
bash lightsail/setup.sh      # or pass a plan: bash lightsail/setup.sh medium_3_0
```

`setup.sh` creates the instance (Ubuntu 24.04, Docker installed on first boot, daily
snapshots on), attaches a static IP, opens ports 80, 443 and 22, waits for Docker, and sets
the repo variables `LIGHTSAIL_HOST` and `LIGHTSAIL_SITE_NAME` (`<ip>.sslip.io`).

Once per repo, set two secrets:

```bash
gh secret set LIGHTSAIL_SSH_KEY < ~/.ssh/simpy-aws-demo.pem
python -m uv run --with bcrypt python -c "import bcrypt,getpass;print(bcrypt.hashpw(getpass.getpass().encode(),bcrypt.gensalt()).decode())"
gh secret set LIGHTSAIL_AUTH_HASH   # paste the hash printed above
```

Deploy: `gh workflow run CD-Lightsail --ref main` (after that, every merge to main deploys).
Site: `https://<ip>.sslip.io`, user `demo`.

## Take it down

```bash
bash lightsail/down.sh   # asks to confirm, offers a snapshot, deletes instance + static IP
```

Data lives on the instance disk, so take the snapshot if the results matter. A new
instance gets a new IP and site name.

## Security notes

- **SSH (22) is open to all IPs**, because GitHub's runners deploy from changing addresses.
  Login is by key only: `user-data.sh` turns off passwords and root login.
- **The SSH private key is stored as a GitHub secret** (long-lived). Pattern 1 avoids this
  with OIDC; that is the trade for Lightsail's simplicity. Rotate it by making a new key
  pair and updating the secret.
- **The GHCR image can stay private.** Each deploy logs the server in with the job's
  short-lived `GITHUB_TOKEN` and logs out afterwards.

## Files

| Path | What it is |
| --- | --- |
| `lightsail/setup.sh` | Create the instance, static IP, firewall, snapshots; set repo variables |
| `lightsail/down.sh` | Optional snapshot, then delete instance and static IP; clear repo variables |
| `lightsail/user-data.sh` | First boot: SSH hardening, Docker, `/opt/app` |
| `lightsail/remote-deploy.sh` | Runs on the instance over SSH: pull image, write `.env`, `docker compose up -d` |
| `.github/workflows/cd-lightsail.yml` | CD: build, push to GHCR, deploy over SSH (skipped while no instance) |
