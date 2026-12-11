# Final Project — Trust Me, I'm a DevOps Engineer

Infrastructure as code, configuration management, container delivery and observability
for a three-tier AWS deployment, built end to end in `ap-southeast-1`.

| | URL |
|---|---|
| **Application** | https://web.meistericham.com |
| **Monitoring (Grafana)** | https://monitoring.meistericham.com |
| **Repository** | https://github.com/meistericham/devops-final-project |
| **Documentation** | https://meistericham.github.io/devops-final-project/ |

---

## 1. What this builds

```
                            ┌──────────────────────────────────────────────┐
                            │  Cloudflare                                  │
   browser ──── HTTPS ────▶ │  web.devops…        monitoring.devops…       │
                            └───────┬─────────────────────┬────────────────┘
                                    │ DNS → EIP           │ Tunnel (outbound)
                            ┌───────▼────────┐    ┌───────▼─────────┐
                            │  AWS ap-southeast-1                │
  ┌─────────────────────────┴────────────────────────────────────┴──────────────┐
  │ devops-vpc  10.0.0.0/24                                                     │
  │                                                                             │
  │  ┌── public 10.0.0.0/25 ─────────┐   ┌── private 10.0.0.128/25 ──────────┐  │
  │  │ web server   10.0.0.5         │   │ controller   10.0.0.135           │  │
  │  │  · ship container :80         │   │  · Ansible control node           │  │
  │  │  · node_exporter :9100        │   │                                   │  │
  │  │  · Elastic IP                 │   │ monitoring   10.0.0.136           │  │
  │  │  · SG devops-public-sg        │   │  · Prometheus :9090               │  │
  │  └────────────┬──────────────────┘   │  · Grafana    :3000               │  │
  │               │ NAT                  │  · cloudflared                    │  │
  │  IGW ────────►┴──── devops-ngw ◄─────┤  · SG devops-private-sg           │  │
  └──────────────────────────────────────┴───────────────────────────────────┘  │
                                                                                │
  ECR  devops-bootcamp/final-project-hisyam ──▶ pulled by web server (IAM role)
  S3   devops-bootcamp-terraform-hisyam     ──▶ Terraform remote state
```

Three servers, three jobs, one VPC. Nothing in the private subnet accepts inbound
traffic from the internet.

---

## 2. Repository layout

```
.
├── app/                      # the containerised application
│   ├── Dockerfile            # multi-stage, non-root UID 10001
│   ├── server.py             # stdlib HTTP server + /healthz
│   └── index.html
├── terraform/
│   ├── backend/              # phase 0: the S3 bucket that holds the main state
│   ├── main.tf               # main state backend + provider
│   ├── versions.tf
│   ├── variables.tf          # every name/CIDR from the brief lives here
│   ├── network.tf            # VPC, subnets, SGs, route tables, IGW, NAT
│   ├── compute.tf            # 3 × EC2, Elastic IP, SSM instance profile
│   ├── ecr.tf                # image registry + lifecycle policy
│   └── outputs.tf
├── ansible/
│   ├── ansible.cfg
│   ├── requirements.yml      # pinned Galaxy roles + collections
│   ├── inventory/hosts.yml
│   ├── inventory/group_vars/all.yml
│   ├── playbooks/
│   │   ├── site.yml          # one entrypoint, tagged per phase
│   │   ├── 00-base.yml
│   │   ├── 10-docker.yml
│   │   ├── 20-app.yml
│   │   ├── 30-monitoring.yml
│   │   └── 40-tunnel.yml
│   ├── templates/            # prometheus.yml, grafana provisioning
│   └── files/grafana-dashboard.json
├── .github/workflows/
│   ├── terraform-plan.yml    # plan gate on PRs
│   ├── build-push-ecr.yml    # build + smoke test + push
│   └── docs.yml              # publish this README to GitHub Pages
├── tests/                    # local integration harness (AL2023 containers)
└── docs/evidence/            # captured proof for the rubric
```

---

## 3. Prerequisites

```bash
brew install hashicorp/tap/terraform ansible cloudflared
pipx install ansible-lint
aws configure sso            # or: aws login
aws sso login
```

Ansible collections (pinned in `ansible/requirements.yml`):

```bash
cd ansible && ansible-galaxy install -r requirements.yml
```

---

## 4. Deploy, in order

### Phase 0 — state backend (run once, local state)

```bash
cd terraform/backend
terraform init
terraform apply
terraform output -raw bucket_name   # must match terraform/main.tf
```

### Phase 1 — infrastructure

```bash
cd terraform
terraform init
terraform plan  -out=tfplan
terraform apply tfplan

terraform output web_public_ip      # → point DNS here
terraform output ecr_repository_url
```

What gets created: VPC, two subnets, IGW, NAT + EIP, two route tables, two security
groups, three EC2 instances at fixed private IPs, one Elastic IP on the web server, an
ECR repository, and an IAM role granting SSM + ECR pull.

### Phase 2 — build and push the image

```bash
aws ecr get-login-password --region ap-southeast-1 \
  | docker login --username AWS --password-stdin "$(terraform -chdir=terraform output -raw ecr_repository_url | cut -d/ -f1)"

cd app
docker build --platform linux/arm64 -t "$(terraform -chdir=../terraform output -raw ecr_repository_url):latest" .
docker push "$(terraform -chdir=../terraform output -raw ecr_repository_url):latest"
```

Or let CI do it: a push to `main` touching `app/` triggers `build-push-ecr.yml`, which
smoke-tests `/healthz` before pushing.

### Phase 3 — configure, via Ansible from the controller

Ansible does **not** run from the laptop. It runs on the controller instance
(`10.0.0.135`), reached over SSM:

```bash
aws ssm start-session --target "$(terraform -chdir=terraform output -raw controller_instance_id)"
```

On the controller:

```bash
sudo dnf install -y git ansible
git clone https://github.com/meistericham/devops-final-project
cd devops-final-project/ansible
ansible-galaxy install -r requirements.yml

export ECR_REGISTRY="$(aws ecr describe-repositories \
  --repository-names devops-bootcamp/final-project-hisyam \
  --query 'repositories[0].repositoryUri' --output text | cut -d/ -f1)"
export GRAFANA_ADMIN_PASSWORD='…'
export CF_TUNNEL_ID='…'
export CF_TUNNEL_TOKEN='…'

ansible-playbook playbooks/site.yml
```

Tags let you run one phase at a time — useful for demonstrating each rubric section:

```bash
ansible-playbook playbooks/site.yml --tags configuration   # Docker
ansible-playbook playbooks/site.yml --tags monitoring      # Prometheus + Grafana
ansible-playbook playbooks/site.yml --tags app             # container deploy
ansible-playbook playbooks/site.yml --tags tunnel          # Cloudflare Tunnel
```

### Phase 4 — DNS and TLS

1. Cloudflare DNS: `A` record `web` (`web.meistericham.com`) → the Elastic IP (`web_public_ip`), proxied with a per-hostname SSL Flexible rule.
2. `cloudflared tunnel create devops-monitoring` → note the tunnel ID and credentials.
3. `cloudflared tunnel route dns devops-monitoring monitoring.meistericham.com`.
4. SSL/TLS mode: **Flexible** (the tunnel terminates TLS at Cloudflare; Grafana speaks
   plain HTTP on `localhost:3000`).

Neither server accepts inbound traffic from the internet — the web server is reached
via Cloudflare's proxy, and Grafana exclusively through the outbound tunnel.

---

## 5. Design decisions worth defending

**State lives in S3 from the first `apply`.** `terraform/backend` is a separate stack
because it cannot hold its own state; it stays on local state and is applied once. Locking
uses S3 native `use_lockfile` rather than DynamoDB — Terraform ≥ 1.10 removed the need
for a second service, which is one less thing to pay for and secure.

**The brief's table is data, not prose.** Every name, CIDR, and private IP from the
reference slide is a `variable` with a default, so the plan can be diffed against the
brief. `region` has a validation block that *refuses* anything but `ap-southeast-1`.

**No SSH key pair exists.** All three instances get
`AmazonSSMManagedInstanceCore`, and Session Manager is the only path to the private
tier. Setting `allow_ssh_from_vpc = false` removes the port-22 rules entirely — the
configuration-management bonus, and a smaller attack surface.

**The Docker role was replaced by the distro package.** `geerlingguy.docker` adds
`download.docker.com` to AL2023, where its repo-add path skips GPG verification and
404s. AL2023 already ships Docker ≥ 25 from its own repo, so `10-docker.yml` installs
`docker` directly. That is the difference between a playbook that works and one that
looks like it should.

**`curl` is deliberately absent from the package list.** AL2023 ships `curl-minimal`,
which conflicts with the full `curl` package; installing `curl` makes `dnf` depsolve fail
with several hundred lines of "conflicts with". `curl-minimal` already provides the
binary.

**Config in by bind mount, state in a named volume.** Prometheus's `prometheus.yml` and
Grafana's provisioning tree are bind-mounted from `/opt/monitoring` so Ansible can
re-render them; Grafana's `/var/lib/grafana` is a named volume so dashboards and users
survive `docker rm`.

**Idempotency is a test, not a claim.** Every playbook is run twice in CI, and the
second run must report `changed=0`. See `docs/evidence/`.

---

## 6. Verification

Run the local harness (no AWS account needed). It builds two Amazon Linux 2023
containers, then drives the real playbooks over SSH:

```bash
./tests/run.sh
```

Captured output lives in `docs/evidence/`. Expected shape:

| Check | Command | Expect |
|---|---|---|
| Playbooks parse | `ansible-playbook --syntax-check playbooks/*.yml` | all OK |
| Lint (production profile) | `ansible-lint --exclude roles/ playbooks/` | 0 failures |
| Terraform formatting | `terraform fmt -check -recursive` | clean |
| Terraform validity | `terraform validate` | valid |
| Idempotency | run any playbook twice | 2nd run `changed=0` |
| App health | `curl -f http://<host>/healthz` | `200 ok` |
| Prometheus | `curl -f http://<host>:9090/-/healthy` | `200` |
| Grafana | `curl -f http://<host>:3000/api/health` | `database: ok` |
| node_exporter | `curl -f http://10.0.0.5:9100/metrics` | `200` |

### Live Evidence Screenshots

#### 1. Web Application (`https://web.meistericham.com`)
![Live Web Application](docs/evidence/web-live.png)

#### 2. Grafana Monitoring Dashboard (`https://monitoring.meistericham.com`)
![Grafana Node Exporter Full Dashboard](docs/evidence/grafana-dashboard.png)

#### 3. Cloudflare Tunnel (`devops-monitoring` — Healthy)
![Cloudflare Tunnel Healthy](docs/evidence/cloudflare-tunnel.png)

---

## 7. Tear down

```bash
cd terraform
terraform destroy          # ~2 min: instances, NAT, EIP, VPC, ECR
cd backend && terraform destroy
```

NAT gateway, three instances and an Elastic IP cost roughly **$35–45 per week** if left
running. Destroy between review sessions.

---

## 8. Bonus work

| Bonus | Where | Worth |
|---|---|---|
| Terraform plan gate on PRs | `.github/workflows/terraform-plan.yml` | +3% |
| CI pushes image to ECR | `.github/workflows/build-push-ecr.yml` | +3% |
| Ansible without port 22 | `allow_ssh_from_vpc = false`, SSM only | +3% |
| Docs on a custom domain | `.github/workflows/docs.yml` + `CNAME` | +2% |
| IAM least privilege | dedicated base role; ECR pull scoped policy | +2% |
| Format checks in CI | `terraform fmt -check`, `ansible-lint` | +2% |
| Full IaC coverage | every resource in Terraform, none clicked by hand | +3% |

Not yet done: **+4% "promote image to web server" as a pipeline step.** The deploy is
currently an Ansible run from the controller. Wiring `terraform output` → Ansible from
Actions is the next increment; it needs an OIDC role that trusts GitHub and can hit SSM.
