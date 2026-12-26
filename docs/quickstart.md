# Quickstart: a release gate in 10 minutes

This page starts a small stack, runs the release gate of two versions of one agent, and promotes the version that passes. Version 1 fails the gate and version 2 passes it. For the full product, use [demo.md](demo.md).

## Before you start

| Item | Value |
|---|---|
| Docker | Docker Engine or Docker Desktop with Compose v2 |
| Memory | 8 GB RAM for the stack and the local model |
| Disk | Approximately 10 GB: the images and llama3.2:3b (2 GB) |
| Time | The first start downloads the images and the model. The steps below take approximately 10 minutes after the downloads. |

## 1. Start a small stack

```bash
git clone https://github.com/evenbeam/evenbeam-platform.git
cd evenbeam-platform
cp .env.example .env
make up STACK=ollama     # the core services and Ollama; no labs
make demo                # pulls llama3.2:3b and loads the sample data
```

The core services always run: studio-core, the worker, the gateway, Postgres, Valkey and the UI. `STACK=ollama` adds the local model and does not start the labs, MLflow or monitoring. A gate needs only these services.

Get the admin password: `STUDIO_ADMIN_PASSWORD` in `secrets/studio.env`. Open http://localhost:5173 and sign in as `admin`.

## 2. Gate version 1

1. In the header, select the project **Customer Support**.
2. Open **Agents** → `refund-bot` → version 1 → **Gates**.
3. Select the suite `chat` and click **Run gate**.

The gate runs the 40 refund questions of the suite two times and compares the answers with the expected labels. After approximately 1 minute, the verdict is **FAIL**: version 1 answers "no" every time, and the lower bound of its match rate (about 0.57) is below the threshold 0.70.

## 3. Gate version 2

Do the same steps for version 2. Its prompt states the refund policy in steps. The verdict is **PASS**: the lower bound is about 0.77.

## 4. Promote

1. Sign out and sign in as `lena`, the lead of the team (password `demo-password-1`, or `STUDIO_DEMO_PASSWORD`).
2. On version 1, click **Make candidate**, then **Promote to production**, write a note and confirm. The platform refuses: production needs a PASS gate.
3. Do the same on version 2. The platform accepts. The version shows your note and an **Export** card.

## 5. The same gate from CI

The `evenbeam` CLI runs the same gate and gives the exit code 0 (PASS), 1 (blocked) or 2 (error):

```bash
# An API key: Operate → System → People → New key. Then:
docker compose exec -T -e STUDIO_API_KEY=<key> studio-core \
  evenbeam gate support/refund-bot@v1 --suite chat
echo $?   # 1: version 1 is blocked
```

## On a small machine: a Groq model

Without 8 GB of free memory, use a free Groq model: put `GROQ_API_KEY=<key>` in `.env` (free key: https://console.groq.com/keys), then run `make up-groq && make demo-groq`. The prompts and answers then go to api.groq.com.

The free Groq plan gives 100 requests a day for each model, and one gate of the `chat` suite sends 80. Thus run the gate of version 1 on one day and the gate of version 2 on the next day.

## Next

- [demo.md](demo.md): the full product in 15 minutes, with the labs and Workflow Studio.
- [limits.md](limits.md): what v1 does not do.
- `make down` stops the stack. `make clean` also deletes its data and asks first. `make backup` makes a copy.
