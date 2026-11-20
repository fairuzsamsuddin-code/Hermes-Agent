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

## Notes
- Telegram uses outbound long-polling: no domain, open ports or TLS needed.
- `restart: unless-stopped` brings it back after crashes/reboots.
- Update: `docker compose pull && docker compose up -d`.
- Security: keep `TELEGRAM_ALLOWED_USERS` set; the agent can run tools on the host, so use a dedicated small VPS, not one holding other secrets.
- Verify image name/tag and env var names against the [official Docker docs](https://hermes-agent.nousresearch.com/docs/user-guide/docker) — I couldn't test against the live image from this sandbox.
