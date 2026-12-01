#!/usr/bin/env bash
# One-shot: create a Google Cloud Always Free e2-micro VM and deploy Hermes (Telegram).
# Run in Google Cloud Shell (shell.cloud.google.com, works in a phone browser; already logged in):
#   git clone -b claude/ecstatic-fermi-g0ds4y https://<TOKEN>@github.com/fairuzsamsuddin-code/Hermes-Agent
#   cd Hermes-Agent && bash scripts/gcp-deploy.sh
# Prereq: a project with billing enabled (free-tier needs a card on file; e2-micro in these
# regions stays within Always Free). Re-runnable.
set -euo pipefail

NAME="${NAME:-hermes}"
ZONE="${ZONE:-us-central1-a}"     # Always Free regions: us-west1, us-central1, us-east1
DIR="$(cd "$(dirname "$0")/.." && pwd)"

command -v gcloud >/dev/null || { echo "gcloud not found. Use Google Cloud Shell."; exit 1; }

ask() {
  local v="$1"
  [ -n "${!v:-}" ] && return
  if [ "${3:-}" = silent ]; then read -rsp "$2: " "$v"; echo; else read -rp "$2: " "$v"; fi
  export "$v"
}

PROJECT="${PROJECT:-$(gcloud config get-value project 2>/dev/null || true)}"
[ -n "$PROJECT" ] || { echo "No project set. Run: gcloud config set project <PROJECT_ID>"; exit 1; }
echo "==> Project: $PROJECT  Zone: $ZONE"

BILLING=$(gcloud billing projects describe "$PROJECT" --format='value(billingEnabled)' 2>/dev/null || true)
[ "$BILLING" = True ] || { echo "Billing is not enabled on $PROJECT. Enable it at console.cloud.google.com/billing (card needed; stays \$0 on e2-micro), then rerun."; exit 1; }

gcloud services enable compute.googleapis.com --project "$PROJECT"

# Already launched?
if gcloud compute instances describe "$NAME" --zone "$ZONE" --project "$PROJECT" >/dev/null 2>&1; then
  echo "Instance '$NAME' already exists. Check it: gcloud compute ssh $NAME --zone $ZONE --command 'sudo docker ps'"
  exit 0
fi

ask TELEGRAM_BOT_TOKEN "Telegram bot token (from @BotFather)" silent
ask TELEGRAM_ALLOWED_USERS "Your numeric Telegram user ID (from @userinfobot)"
ask OPENROUTER_API_KEY "OpenRouter API key" silent
[ -n "$TELEGRAM_BOT_TOKEN" ] && [ -n "$TELEGRAM_ALLOWED_USERS" ] && [ -n "$OPENROUTER_API_KEY" ] || { echo "All three values required."; exit 1; }

DCB64=$(base64 -w0 "$DIR/docker-compose.yml")
ENVB64=$(printf 'TELEGRAM_BOT_TOKEN=%s\nTELEGRAM_ALLOWED_USERS=%s\nOPENROUTER_API_KEY=%s\n' \
  "$TELEGRAM_BOT_TOKEN" "$TELEGRAM_ALLOWED_USERS" "$OPENROUTER_API_KEY" | base64 -w0)

SS=$(mktemp); trap 'rm -f "$SS"' EXIT
cat > "$SS" <<SCRIPT
#!/bin/bash
# Runs as root on every boot; idempotent.
if [ ! -f /swapfile ]; then
  fallocate -l 3G /swapfile && chmod 600 /swapfile && mkswap /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
swapon -a
if ! command -v docker >/dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update && apt-get install -y docker.io docker-compose-v2
  systemctl enable --now docker
fi
mkdir -p /opt/hermes
[ -f /opt/hermes/docker-compose.yml ] || echo '$DCB64' | base64 -d > /opt/hermes/docker-compose.yml
if [ ! -f /opt/hermes/.env ]; then
  echo '$ENVB64' | base64 -d > /opt/hermes/.env
  chmod 600 /opt/hermes/.env
fi
cd /opt/hermes && docker compose up -d
SCRIPT

echo "==> Creating e2-micro (free tier: standard disk, free region)"
gcloud compute instances create "$NAME" \
  --project "$PROJECT" --zone "$ZONE" \
  --machine-type e2-micro \
  --image-family ubuntu-2404-lts-amd64 --image-project ubuntu-os-cloud \
  --boot-disk-size 30GB --boot-disk-type pd-standard \
  --metadata-from-file startup-script="$SS"

cat <<MSG

SUCCESS: VM '$NAME' created. Startup (swap + Docker + image pull) takes ~5 min on 1 GB RAM.
Then message your bot on Telegram.
Debug:  gcloud compute ssh $NAME --zone $ZONE --command 'sudo docker compose -f /opt/hermes/docker-compose.yml logs --tail 50'
Startup log: gcloud compute instances get-serial-port-output $NAME --zone $ZONE | tail -40
IMPORTANT: set a \$1 budget alert at console.cloud.google.com/billing/budgets
MSG
