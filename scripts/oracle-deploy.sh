#!/usr/bin/env bash
# One-shot: create an Oracle Always Free ARM VM and deploy Hermes (Telegram) on it.
# Run in OCI Cloud Shell (browser, works on a phone; already authenticated):
#   git clone https://github.com/fairuzsamsuddin-code/Hermes-Agent && cd Hermes-Agent
#   bash scripts/oracle-deploy.sh
# Secrets come from env vars or a silent prompt. Re-runnable: reuses network, retries on
# "Out of host capacity" until it gets a VM.
set -euo pipefail

NAME="${NAME:-hermes}"
RETRY_SLEEP="${RETRY_SLEEP:-60}"
MAX_TRIES="${MAX_TRIES:-720}"          # ~12h at 60s
SHAPES=("2:12" "1:6" "micro")          # A1 OCPU:GB tried first, then x86 E2.1.Micro (1 GB, always free)

command -v oci >/dev/null || { echo "oci CLI not found. Use OCI Cloud Shell."; exit 1; }
command -v jq  >/dev/null || { echo "jq not found."; exit 1; }

ask() { # ask VAR "prompt" [silent]
  local v="$1"
  [ -n "${!v:-}" ] && return
  if [ "${3:-}" = silent ]; then read -rsp "$2: " "$v"; echo; else read -rp "$2: " "$v"; fi
  export "$v"
}
ask TELEGRAM_BOT_TOKEN "Telegram bot token (from @BotFather)" silent
ask TELEGRAM_ALLOWED_USERS "Your numeric Telegram user ID (from @userinfobot)"
ask OPENROUTER_API_KEY "OpenRouter API key" silent
[ -n "$TELEGRAM_BOT_TOKEN" ] && [ -n "$TELEGRAM_ALLOWED_USERS" ] && [ -n "$OPENROUTER_API_KEY" ] || { echo "All three values required."; exit 1; }

TENANCY="${OCI_TENANCY:-$(oci iam availability-domain list --query 'data[0]."compartment-id"' --raw-output)}"
C="${COMPARTMENT_ID:-$TENANCY}"
echo "==> Compartment: $C"

# --- SSH key (for emergency access; agent itself needs no SSH) ---
KEY="$HOME/.ssh/hermes_oci"
mkdir -p "$HOME/.ssh"
[ -f "$KEY" ] || ssh-keygen -t rsa -b 4096 -N '' -f "$KEY" -q

# --- Network (idempotent by display name) ---
VCN=$(oci network vcn list -c "$C" --display-name "$NAME-vcn" --lifecycle-state AVAILABLE --query 'data[0].id' --raw-output 2>/dev/null || true)
if [ -z "$VCN" ] || [ "$VCN" = null ]; then
  echo "==> Creating network"
  VCN=$(oci network vcn create -c "$C" --display-name "$NAME-vcn" --cidr-block 10.0.0.0/16 --wait-for-state AVAILABLE --query 'data.id' --raw-output)
  IGW=$(oci network internet-gateway create -c "$C" --vcn-id "$VCN" --is-enabled true --wait-for-state AVAILABLE --query 'data.id' --raw-output)
  RT=$(oci network vcn get --vcn-id "$VCN" --query 'data."default-route-table-id"' --raw-output)
  oci network route-table update --rt-id "$RT" --force \
    --route-rules "[{\"destination\":\"0.0.0.0/0\",\"destinationType\":\"CIDR_BLOCK\",\"networkEntityId\":\"$IGW\"}]" >/dev/null
  oci network subnet create -c "$C" --vcn-id "$VCN" --display-name "$NAME-subnet" --cidr-block 10.0.0.0/24 \
    --wait-for-state AVAILABLE >/dev/null
fi
SUBNET=$(oci network subnet list -c "$C" --vcn-id "$VCN" --query 'data[0].id' --raw-output)

# --- Image: newest Ubuntu aarch64 ---
IMAGE=$(oci compute image list -c "$C" --operating-system "Canonical Ubuntu" --shape VM.Standard.A1.Flex \
  --sort-by TIMECREATED --sort-order DESC --query 'data[0].id' --raw-output)
IMAGE_X86=$(oci compute image list -c "$C" --operating-system "Canonical Ubuntu" --shape VM.Standard.E2.1.Micro \
  --sort-by TIMECREATED --sort-order DESC --query 'data[0].id' --raw-output)
echo "==> Images: arm=$IMAGE x86=$IMAGE_X86"

# --- cloud-init: install docker, write .env, start Hermes ---
UD=$(mktemp); trap 'rm -f "$UD"' EXIT
DCB64=$(base64 -w0 "$(dirname "$0")/../docker-compose.yml")
ENVB64=$(printf 'TELEGRAM_BOT_TOKEN=%s\nTELEGRAM_ALLOWED_USERS=%s\nOPENROUTER_API_KEY=%s\n' \
  "$TELEGRAM_BOT_TOKEN" "$TELEGRAM_ALLOWED_USERS" "$OPENROUTER_API_KEY" | base64 -w0)
cat > "$UD" <<CI
#cloud-config
package_update: true
packages: [docker.io, docker-compose-v2]
runcmd:
  - fallocate -l 3G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile && echo '/swapfile none swap sw 0 0' >> /etc/fstab
  - systemctl enable --now docker
  - mkdir -p /opt/hermes
  - echo '$DCB64' | base64 -d > /opt/hermes/docker-compose.yml
  - echo '$ENVB64' | base64 -d > /opt/hermes/.env
  - chmod 600 /opt/hermes/.env
  - cd /opt/hermes && docker compose up -d
CI

ADS=$(oci iam availability-domain list -c "$TENANCY" --query 'data[].name' | jq -r '.[]')
SSHKEY="$KEY.pub"

# --- Already launched on a previous run? ---
EXIST=$(oci compute instance list -c "$C" --display-name "$NAME" --query 'data[?"lifecycle-state"!=`TERMINATED`&&"lifecycle-state"!=`TERMINATING`]|[0].id' --raw-output 2>/dev/null || true)
if [ -n "$EXIST" ] && [ "$EXIST" != null ]; then
  IP=$(oci compute instance list-vnics --instance-id "$EXIST" --query 'data[0]."public-ip"' --raw-output)
  echo "Instance already exists: $EXIST  public IP $IP. Nothing to do; message your bot."; exit 0
fi

# --- Launch with retry across ADs/shapes (handles "Out of host capacity") ---
for ((i=1; i<=MAX_TRIES; i++)); do
  for AD in $ADS; do
    for S in "${SHAPES[@]}"; do
      if [ "$S" = micro ]; then
        SHAPE_ARGS=(--shape VM.Standard.E2.1.Micro --image-id "$IMAGE_X86"); BV=50
      else
        O=${S%%:*}; M=${S##*:}
        SHAPE_ARGS=(--shape VM.Standard.A1.Flex --shape-config "{\"ocpus\":$O,\"memoryInGBs\":$M}" --image-id "$IMAGE"); BV=50
      fi
      echo "==> Try $i: AD=$AD shape=$S"
      if OUT=$(oci compute instance launch -c "$C" --availability-domain "$AD" --display-name "$NAME" \
          "${SHAPE_ARGS[@]}" --subnet-id "$SUBNET" --assign-public-ip true \
          --ssh-authorized-keys-file "$SSHKEY" --user-data-file "$UD" \
          --boot-volume-size-in-gbs 50 --wait-for-state RUNNING 2>&1); then
        ID=$(echo "$OUT" | jq -r '.data.id')
        IP=$(oci compute instance list-vnics --instance-id "$ID" --query 'data[0]."public-ip"' --raw-output)
        echo; echo "SUCCESS: instance $ID  public IP $IP"
        echo "Cloud-init needs ~3-5 min (docker install + image pull). Then message your bot on Telegram."
        echo "Debug: ssh -i $KEY ubuntu@$IP 'cd /opt/hermes && sudo docker compose logs --tail 50'"
        exit 0
      elif echo "$OUT" | grep -qi -E '"status": 429|TooManyRequests'; then
        echo "   rate limited by Oracle, backing off 120s"; sleep 120
      elif echo "$OUT" | grep -qi -E 'out of (host )?capacity|InternalError|LimitExceeded.*capacity'; then
        echo "   no capacity here: $(echo "$OUT" | jq -r '.message // empty' 2>/dev/null | head -c 200)"
      else
        echo "$OUT" | tail -5; echo "Non-capacity error; stopping."; exit 1
      fi
      sleep 10
    done
  done
  sleep "$RETRY_SLEEP"
done
echo "Gave up after $MAX_TRIES tries."; exit 1
