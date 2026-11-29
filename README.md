# simpy-aws-demo

A small SimPy web app hosted on AWS with CI/CD. It simulates a made-up production line: jobs arrive and pass through three stations in order (Cut → Assemble → Test), each with N machines. On the web page you set machines per station, arrival rate and hours to simulate, press Run, and get jobs finished, utilization per station and the bottleneck.

The app is a Flask web page plus a Redis job queue (RQ) and a separate worker that runs the simulation, so long runs never block the page.

## Hosting: two patterns

The same Docker Compose stack (caddy, web, redis, worker) on one server, hosted two ways:

| | Pattern 2: Lightsail (primary) | Pattern 1: EC2 |
| --- | --- | --- |
| Best for | A few users, short runs, lowest cost and effort | Company-style setup: IaC, IAM, no stored keys |
| Server | Lightsail 2 GB plan, static IP included | EC2 t3.small + EBS + Elastic IP |
| Provisioning | `lightsail/setup.sh` / `down.sh` | CloudFormation: `infra/up.sh` / `down.sh` |
| Image registry | GHCR | ECR |
| Deploy | SSH from GitHub Actions | SSM Run Command (OIDC login, no stored keys) |
| Password hash | GitHub secret | SSM Parameter Store |
| Backups | Daily automatic snapshots | None (EC2 data is throwaway) |
| Cost while up | about $12/month | about $21/month |

Each CD workflow deploys automatically only while its server exists, so you can run either pattern or both.

Pattern 2 details: [`lightsail/README.md`](lightsail/README.md). Pattern 1 details below.

## Architecture

![Architecture diagram](docs/architecture.svg)

**Running a simulation**

1. A viewer opens `https://<ip>.sslip.io` (port 443; port 80 is open only for the certificate check).
2. Caddy handles HTTPS, asks for a password and passes the request to the Flask web app.
3. Pressing Run puts a job on the Redis queue.
4. The worker takes the job, runs the SimPy model and saves the results to Redis for the page to show.
5. Caddy gets and renews the Let's Encrypt certificate on its own.

**Shipping a change**

1. Every push runs CI on GitHub Actions (ruff + pytest).
2. When CI passes on main, CD builds the Docker image, tagged with the commit SHA.
3. Lightsail (`cd-lightsail.yml`): pushes the image to GHCR, then runs [`lightsail/remote-deploy.sh`](lightsail/remote-deploy.sh) on the server over SSH.
4. EC2 (`cd.yml`): gets a one-hour AWS login through OIDC (only this repo's main branch can use the role), pushes the image to ECR, then runs [`deploy/remote-deploy.sh`](deploy/remote-deploy.sh) on the server as an SSM Run Command.
5. On the server, the script pulls the image, copies the compose file and Caddyfile out of it (so they always match the code), writes the password hash to `.env`, and runs `docker compose up -d`.

Redeploy without a code change: `gh workflow run CD-Lightsail` or `gh workflow run CD`.

## Run locally

Needs [uv](https://docs.astral.sh/uv/) and a Redis server on `localhost:6379` (or set `REDIS_URL`).

```sh
uv run flask --app simpy_aws_demo.app run      # web page on http://127.0.0.1:5000
uv run flask --app simpy_aws_demo.app worker   # in a second terminal
uv run pytest
uv run ruff check
```

## Bring it up and take it down

**Pattern 2 (Lightsail):** full steps in [`lightsail/README.md`](lightsail/README.md).

```sh
bash lightsail/setup.sh   # create the instance; then set two secrets and run CD-Lightsail
bash lightsail/down.sh    # offers a snapshot, then deletes everything
```

**Pattern 1 (EC2):**

```sh
bash infra/up.sh     # create or update the stack, set GitHub variables, deploy; prints the site address
bash infra/down.sh   # delete everything (asks you to type "delete"); cost goes to $0
```

- `up.sh` allows HTTPS from your current public IP, or pass another one: `bash infra/up.sh 1.2.3.4`. Run it again whenever your home IP changes.
- A fresh stack takes about 15 minutes, mostly waiting. Each new stack gets a new Elastic IP, so the site address changes after a down and up.
- Before the first `up.sh`: `aws login`, `gh` logged in as the repo owner, and the login password hash stored once in SSM Parameter Store as `/simpy-aws-demo/auth-hash` (`up.sh` prints the commands if it is missing). `down.sh` keeps it.
- `up.sh` sets the repo variables `AWS_ROLE_ARN`, `INSTANCE_ID` and `SITE_NAME`; `down.sh` removes `INSTANCE_ID`.
- Stack outputs (instance ID, IP, site name, ECR URI, deploy role ARN): `aws cloudformation describe-stacks --stack-name simpy-aws-demo`.
- Using a fork: change the `GitHubRepo` default in `infra/stack.yml` to your repo's OIDC subject prefix. This repo uses GitHub's immutable form (`owner@id/name@id`); `gh api repos/OWNER/REPO/actions/oidc/customization/sub` shows yours.

## EC2 services and cost (Pattern 1)

All resources are in one CloudFormation template, [`infra/stack.yml`](infra/stack.yml), in us-east-1.

| Service | What it does here | Cost / month |
|---|---|---|
| EC2 (t3.small, x86) | The server. x86 so GitHub's normal runners build the image without cross-building. | $15.18 |
| EBS (20 GB gp3, encrypted) | The server's disk | $1.60 |
| Elastic IP | Fixed address, so the `<ip>.sslip.io` name and certificate stay valid | $3.65 |
| ECR | Private image repository; keeps the last 10 images and scans each push | under $0.50 |
| IAM | GitHub OIDC deploy role (push images, deploy to this one instance); instance role | $0 |
| Systems Manager | Run Command for deploys; Session Manager for an admin shell, so SSH stays closed | $0 |
| SSM Parameter Store | The bcrypt hash of the site password, outside the repo and the stack | $0 |
| VPC + security group | Default VPC; 443 from allowed IPs, 80 open for the certificate check | $0 |
| **Total** | | **about $21** |

Prices are us-east-1 on-demand for a full month (730 hours). Outside AWS, all free: GitHub Actions, Let's Encrypt and [sslip.io](https://sslip.io) (a DNS name for the IP, so no domain to buy).

**Does the cost grow with use?** Almost not. The server, disk and IP are billed by the hour, busy or idle; ECR storage is capped; data out is within the 100 GB/month free allowance. One exception: a t3 instance starts in CPU "unlimited" mode, so if heavy runs keep the CPU above its 20% baseline after saved credits run out, AWS charges $0.05 per vCPU-hour extra (worst case, both vCPUs at 100% all month, about $58). Switching the instance to "standard" CPU mode makes it slow down instead of billing more.

## Repository layout

| Path | What it is |
|---|---|
| `src/simpy_aws_demo/sim.py` | The SimPy model of the production line |
| `src/simpy_aws_demo/app.py` | Flask pages, the RQ queue and the `flask worker` command |
| `tests/` | pytest tests (Redis faked with fakeredis) |
| `Dockerfile` | One image for both the web app (gunicorn) and the worker |
| `deploy/compose.yml`, `deploy/Caddyfile` | What runs on the server: caddy, web, worker, redis (both patterns) |
| `lightsail/` | Pattern 2: setup, teardown, first-boot and deploy scripts |
| `infra/` | Pattern 1: CloudFormation template, `up.sh`, `down.sh` |
| `deploy/remote-deploy.sh` | Pattern 1 deploy script, run on the EC2 server through SSM |
| `.github/workflows/` | `ci.yml` (ruff, pytest), `cd-lightsail.yml`, `cd.yml` |
