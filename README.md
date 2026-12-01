# Always-on Hermes Agent on Telegram (no laptop needed)

Hermes runs in a container on a cloud host 24/7. Telegram is the only interface,
so you can do all of it from your phone.

## 1. Phone-only prerequisites (5 min)
1. Telegram -> **@BotFather** -> `/newbot` -> copy the **bot token**.
2. Telegram -> **@userinfobot** -> copy your **numeric user ID**.
3. Get an LLM key (e.g. [OpenRouter](https://openrouter.ai) — one key, many models, pay-per-use).

## 2. Pick a host (all phone-friendly)
| Option | Cost | Effort |
|---|---|---|
| **Railway** one-click "Hermes - Telegram" template | ~$5/mo | Easiest: paste the 3 values above as variables, deploy |
| **Hetzner/DigitalOcean VPS** (smallest tier) | ~$4-6/mo | Use a phone SSH app (Termius), then step 3 |
| Fly.io / Render | varies | Deploy the compose image, attach a persistent volume at `/opt/data` |

Needs a **persistent volume** at `/opt/data`, or the agent forgets everything on redeploy.

## 3. VPS quick start
```bash
git clone https://github.com/fairuzsamsuddin-code/Hermes-Agent && cd Hermes-Agent
cp .env.example .env && nano .env      # fill in the 3 values
docker compose up -d
docker compose logs -f hermes          # watch it connect
```
Then message your bot on Telegram. Verify with `docker compose exec hermes hermes gateway status --deep`.

If the image needs first-time setup instead of env vars, run the wizard once:
`docker compose run --rm hermes setup` (choose Telegram), then `docker compose up -d`.

## Automated Oracle deploy (recommended, phone-only)
1. Do step 1 above (bot token, your numeric ID, OpenRouter key).
2. Log in at cloud.oracle.com, tap the **Cloud Shell** icon (top bar, `>_`).
3. Run:
```bash
git clone https://github.com/fairuzsamsuddin-code/Hermes-Agent && cd Hermes-Agent
bash scripts/oracle-deploy.sh
```
It prompts for the 3 secrets (hidden), creates the network + Always Free ARM VM, retries automatically through "Out of host capacity", and installs Docker and starts Hermes via cloud-init. Message your bot after ~5 min. Keep Cloud Shell open while it retries (sessions time out after ~20 min idle; just re-run, it reuses the network).
Secrets are stored in the VM's instance metadata and `/opt/hermes/.env` (mode 600).

## Free hosting: Oracle Cloud Always Free (ARM), manual steps
Best $0 option. Needs a credit card for identity check; the Always Free resources aren't charged. (Details change; confirm on Oracle's site.)

1. Sign up at cloud.oracle.com (works in a phone browser). Pick your **home region** carefully: it can't be changed, and ARM capacity varies.
2. Console -> **Compute -> Instances -> Create instance**:
   - Image: **Ubuntu 22.04/24.04** (aarch64)
   - Shape: **Ampere A1 Flex**, e.g. 2 OCPU / 12 GB (free allowance is up to 4 OCPU / 24 GB total)
   - Networking: assign a public IP. No inbound ports needed for Telegram, so leave only SSH (22).
   - SSH keys: choose "generate key pair" and **download the private key** (on a phone, save to Files, then import into Termius).
3. If you get **"Out of host capacity"**, retry later, try another availability domain, or drop to 1 OCPU / 6 GB. This is the common snag.
4. SSH in (user `ubuntu`) and install Docker:
```bash
sudo apt-get update && sudo apt-get install -y docker.io docker-compose-v2 git
sudo usermod -aG docker ubuntu && newgrp docker
```
5. Deploy using the **VPS quick start** above (`git clone`, fill `.env`, `docker compose up -d`). The `nousresearch/hermes-agent:latest` image is multi-arch (`amd64` + `arm64`, verified on Docker Hub 2026-11-20), so it runs natively on Oracle's ARM VMs.
6. Keep it alive: Oracle may reclaim Always Free instances that sit idle for ~7 days (very low CPU/network/memory use). A constantly polling Telegram bot usually counts as activity, but converting the account to Pay-As-You-Go (still $0 within free limits) is the common way to avoid reclamation.

Free model tip: set `OPENROUTER_API_KEY` and choose a `:free` model in Hermes's model config; expect rate limits.

## Automated Google Cloud deploy
Open shell.cloud.google.com (Cloud Shell, phone-friendly), enable billing on your project, then:
```bash
git clone -b claude/ecstatic-fermi-g0ds4y https://github.com/fairuzsamsuddin-code/Hermes-Agent && cd Hermes-Agent
bash scripts/gcp-deploy.sh
```
Creates an Always Free e2-micro (us-central1, standard disk), adds swap, installs Docker, starts Hermes. Re-runnable.

## Free hosting: Google Cloud e2-micro, manual steps
Always Free VM, runs 24/7. Only **1 GB RAM**, so swap is required. Free-tier terms change; confirm on Google's "Free Cloud Features" page. Needs a card for sign-up.

1. Sign up at cloud.google.com/free and create a project.
2. Console -> **Compute Engine -> VM instances -> Create instance** (enable the API if asked):
   - Region: **us-west1**, **us-central1** or **us-east1** (free tier is limited to these)
   - Machine type: **e2-micro**
   - Boot disk: **Standard persistent disk** (not Balanced/SSD, which isn't free), Ubuntu 24.04 LTS, up to 30 GB
   - Firewall: leave HTTP/HTTPS **unchecked** (Telegram needs no inbound ports)
3. Connect: click **SSH** next to the instance (opens a browser terminal, works on a phone).
4. Add swap (the image is ~1.1 GB, so this prevents out-of-memory kills):
```bash
sudo fallocate -l 3G /swapfile && sudo chmod 600 /swapfile
sudo mkswap /swapfile && sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
free -h    # should show ~3G swap
```
5. Install Docker and deploy:
```bash
sudo apt-get update && sudo apt-get install -y docker.io docker-compose-v2 git
sudo usermod -aG docker $USER && newgrp docker
git clone https://github.com/fairuzsamsuddin-code/Hermes-Agent && cd Hermes-Agent
cp .env.example .env && nano .env      # token, user ID, OpenRouter key
docker compose up -d && docker compose logs -f hermes
```
6. Message your bot. If the container keeps restarting, run `docker compose logs hermes` and `free -h`; repeated `Killed` means out of memory (raise swap to 4 GB).

Cost watch-outs: stay on e2-micro + standard disk in a free region, and set a **budget alert** (Billing -> Budgets) at $1 so any mistake emails you. Egress beyond the free allowance is billed, but a Telegram bot uses very little.

## Notes
- Telegram uses outbound long-polling: no domain, open ports or TLS needed.
- `restart: unless-stopped` brings it back after crashes/reboots.
- Update: `docker compose pull && docker compose up -d`.
- Security: keep `TELEGRAM_ALLOWED_USERS` set; the agent can run tools on the host, so use a dedicated small VPS, not one holding other secrets.
- Verify image name/tag and env var names against the [official Docker docs](https://hermes-agent.nousresearch.com/docs/user-guide/docker) — I couldn't test against the live image from this sandbox.
