<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/evenbeam/evenbeam/main/docs/brand/evenbeam-logo-dark.svg">
    <img alt="Evenbeam" src="https://raw.githubusercontent.com/evenbeam/evenbeam/main/docs/brand/evenbeam-logo.svg" height="48">
  </picture>
</p>

# evenbeam-platform

> Part of **[Evenbeam](https://github.com/evenbeam/evenbeam)**: open-source platform to build, evaluate and safely ship LLM agents.

_Formerly LLMOps Studio._

**The Docker Compose stack of Evenbeam: one command starts studio-core, the UI, the gateway, the labs and the shared services.**

> This README uses ASD-STE100 Simplified Technical English.

> Read [docs/limits.md](docs/limits.md) before you use the platform for a decision: what v1 does not do, and what its numbers do not show.

## Contents

- [Architecture](#architecture)
- [Fixed port contract](#fixed-port-contract)
- [Quick start](#quick-start)
- [Benchmarks](#benchmarks)
- [Build architecture](#build-architecture-one-shared-python-image)
- [Extension points](#extension-points)
- [Roadmap](#roadmap)
- [License](#license)

The changes of each release are in [CHANGELOG.md](CHANGELOG.md).

## Architecture

Each lab and the studio live in their own repository. This repository holds only the compose file, the shared services and the scripts. All services use one Ollama, one ChromaDB and one MLflow, thus one small GPU is enough.

```mermaid
flowchart LR
    UI["studio-ui :5173"] --> Core["studio-core :8000<br/>registry, gates, audit"]
    Core --> PG[("Postgres")]
    Core --> VK[("Valkey")]
    VK --> W["studio-worker xN"]
    Beat["studio-beat<br/>nightly check, reaper"] --> VK
    Core -->|HTTP| Labs["labs :8002-8006<br/>rag, prompt, schema, review, memory"]
    W -->|HTTP| Labs
    W --> GW["evenbeam-gateway :8080<br/>keys, limits, egress, metrics"]
    Labs --> GW
    GW --> Ollama["Ollama"]
    GW -.->|optional| Remote["remote providers (Groq)"]
    Labs --> Chroma[("ChromaDB")]
    Labs --> MLflow["MLflow"]
    GW --> Prom["Prometheus, Grafana"]
```

All model calls go through [evenbeam-gateway](https://github.com/evenbeam/evenbeam-gateway). Each lab and studio-core has its own API key (`make keys`), so Prometheus shows the latency, the tokens and the 429 answers of each service. `EGRESS_MODE=local-only` (default) blocks remote providers. An admin changes the mode and enters provider keys in the app (**Operate > Providers**); no restart is necessary. `EGRESS_LOCKED=true` keeps the mode. `make egress-test` runs the stack on a network without internet access. Telemetry is off in every image.

The stack starts with one command. Compose profiles select the services:

| Profile | Services | Memory (approx.) |
|---|---|---|
| (core, always) | gateway, valkey, postgres, studio-core, studio-worker, studio-beat, studio-ui | 2.5 GB |
| `ollama` | the local model server (the model needs more memory) | 1 GB |
| `lab-prompt`, `lab-schema`, `lab-review` | one lab each | 0.5 to 0.7 GB |
| `lab-memory`, `lab-rag` | one lab each, with ChromaDB | 1 to 1.2 GB |
| `mlflow` | experiment tracking. Without it, the labs write MLflow runs to a folder in their container. | 0.6 GB |
| `monitoring` | Prometheus and Grafana | 0.5 GB |

```bash
make configure                     # shows RAM and GPU, writes COMPOSE_PROFILES to .env
make up                            # the profiles of .env; without them, all profiles
make up-lite                       # core, ollama and the prompt lab
make up-full                       # all profiles
make up STACK="core ollama lab-rag"
make smoke                         # end-to-end check; skips the services that do not run
make egress-test                   # run the stack without internet access
make down
```

`make up` also stops the services of the profiles that you did not select. The UI hides a lab that does not run, and a run that needs it gets a clear error. `make configure` changes only the `COMPOSE_PROFILES` line of `.env`. An admin turns an installed lab on, off, or on when needed in the app (**Operate > Labs**).

## Fixed port contract

The README and the `.env.example` of each lab use these values.

| Service | Host Port | Container Port | Purpose |
|---|---|---|---|
| LLM Gateway | `8080` | `8080` | Single entry point for LLM calls: keys, limits, egress, metrics |
| Ollama | `11435` | `11434` | LLM inference (GGUF models); labs reach it only through the gateway |
| Valkey | — | `6379` | Gateway limits (db 0); Celery queue and run events of studio (db 1). Internal only |
| ChromaDB | `8088` | `8000` | Vector store |
| MLflow | `5000` | `5000` | Experiment/run tracking |
| Studio Core API | `8000` | `8000` | API, sign-in, agent registry, release gates |
| Studio worker | — | — | Celery worker: executes workflow and gate runs (scale with `--scale studio-worker=N`) |
| Studio beat | — | — | Celery beat: nightly gates of production versions, reaper of lost runs |
| Studio UI | `5173` | `80` (nginx) | React Flow canvas |
| RAG Benchmark Lab | `8002` | `8000` | Chunking/model grid search |
| PromptOps Lab | `8003` | `8000` | Prompt A/B regression |
| Schema Lab | `8004` | `8000` | Structured extraction |
| Review Lab | `8005` | `8000` | Code review: analyzers and one model call |
| Memory Lab | `8006` | `8000` | Conversational memory |
| Postgres | `127.0.0.1:5432` | `5432` | MLflow backend and the `studio` database (only this host can connect) |
| Prometheus *(optional)* | `9090` | `9090` | Metrics collection |
| Grafana | `3001` | `3000` | Dashboards |

Ollama, ChromaDB, MLflow, the labs, Prometheus and Grafana have no sign-in or a weak one, so their ports listen only on `127.0.0.1`. A direct call to a lab or to Ollama does not go through the role, provider and egress checks. `DEV_PORTS_BIND=0.0.0.0` opens them to the network; do not use it on a shared network. The gateway, studio-core and the UI listen on all interfaces.

## Quick start

```bash
git clone https://github.com/evenbeam/evenbeam-platform.git
cd evenbeam-platform
cp .env.example .env
make up            # keys, then the release images from GHCR, then the stack
```

`make up` creates the gateway API keys (`gateway/keys/`) and the stack secrets (`secrets/`), which git ignores. Then it pulls the release images and starts the stack.

| Images | Command |
|---|---|
| Release images from GHCR (`ghcr.io/evenbeam/evenbeam-python`, `evenbeam-gateway`, `evenbeam-ui`) | `make up`. `EVENBEAM_VERSION=v1.0.0` selects a version; the default is `latest`. |
| Build from source (a branch, your changes) | `make build`, then `make up PULL=0`. `STUDIO_REF`, `STUDIO_UI_REF`, `GATEWAY_REF` and `REPO_REFS` select the branches. |

For a first gate in 10 minutes, follow [docs/quickstart.md](docs/quickstart.md).

When an image cannot be pulled, `make up` builds it from source. A tag `vX.Y.Z` of this repository starts the **Release images** workflow, which builds the three images from the same tag of each repository. Your gateway admin key is in `gateway/keys/admin.env`:

```bash
KEY=$(sed -n 's/^LLM_API_KEY=//p' gateway/keys/admin.env)
curl -s localhost:8080/v1/chat/completions -H "Authorization: Bearer $KEY" \
  -H 'content-type: application/json' \
  -d '{"model":"mock","messages":[{"role":"user","content":"ping"}]}'
```

### Studio sign-in and secrets

`make keys` also writes random secrets. No fixed password is in git.

| File | Contents |
|---|---|
| `secrets/studio.env` | The database URL of studio-core and its workers. The first studio admin: user `admin`, password in `STUDIO_ADMIN_PASSWORD`. |
| `secrets/postgres.env` | The password of the Postgres superuser (`mlflow`), for Postgres and MLflow. |
| `secrets/postgres-studio.env` | The password of the `studio` database role. |
| `secrets/grafana.env` | The password of the Grafana user `admin`. |
| `secrets/review-lab.env` | The GitHub webhook secret of review-lab. |
| `gateway/keys/studio-admin.env` | The gateway admin key of studio-core, for the Providers page (key status, egress allowlist). `make keys` adds it to an existing key set and does not change the other keys. |

The script writes only the files that do not exist. Postgres creates the `studio` database when its volume is new. A Postgres volume from before v1.0.0 has the old fixed superuser password: run `make postgres-password` one time. If the volume is older than the `studio` database, run `make studio-db` one time.

### Backup and update

| Task | Command |
|---|---|
| Make a copy of the data | `make backup`. It writes the two databases and the uploaded files to `backups/<date>`. The key for the encrypted texts goes to `secrets/data-keys/`: keep it in another place than the copy. |
| Put a copy back | `make restore FROM=backups/<date>`, then `make up`. It asks first. |
| Update to a new version | `make backup`, then `git pull`, then `make up`. studio-core changes its database tables at the start, and an older version cannot read them. The copy is the only way back. |
| Go back to the old version | Get the old tag of this repository. Then `make restore FROM=backups/<date>` and `EVENBEAM_VERSION=<old version> make up`. |
| Set a new password for an admin who cannot sign in | `make admin-password NAME=admin`. |
| Stop the stack and keep the data | `make down`. |
| Delete the stack and all its data | `make clean`. It asks first. |

A copy does not contain `secrets/` and `gateway/keys/`. Keep them in a safe place: without them, a restore on another computer does not work. The models of Ollama and the data of the labs, Grafana and ChromaDB are also not in the copy.

### Demo

```bash
make demo
```

`make demo` pulls `DEMO_MODEL` (default `llama3.2:3b`) into the stack's Ollama and loads the sample data through the studio API. You can run it again: it does not add items twice. The demo users are `lena` (lead) and `vic` (viewer). The team scenarios also use `can`, `ece`, `murat`, `ali`, `okan` (Support) and `ayse`, `burak` (Knowledge). Their password is `STUDIO_DEMO_PASSWORD` (default `demo-password-1`). Use these users only for a local demo. Follow [docs/demo.md](docs/demo.md) for the script.

`make demo FLEET=100` also loads a fleet: 100 agents in the demo projects, each with one version and one gate. The gates use the `mock` model and go through the normal API and the run queue, so they show the real queue and fleet pages. The default is `FLEET=0`.

`make smoke` signs in as the studio admin and runs a release gate on the mock model. The gate goes through studio-core, Postgres, Valkey, the Celery worker and the gateway.


## Benchmarks

`scripts/benchmark.py` measures a running stack. It uses only the Python standard library.

```bash
python3 scripts/benchmark.py gateway --n 200
STUDIO_PASSWORD=<admin password> python3 scripts/benchmark.py gate --model mock
STUDIO_PASSWORD=<admin password> python3 scripts/benchmark.py gate --model llama3.2:3b
```

- **Latency that the gateway adds:** n calls to the mock model. For each call, the time that the client measures minus the time with the provider (header `X-Upstream-Seconds`). It includes the key check, the rate limit, the queue and the HTTP hops, but not the model.
- **Gate duration:** one gate of the `chat` suite (40 items) for a new version of the agent `bench-<model>` in team `support`. It needs the demo data (`make demo`).

Results are given with n, as p50 and p95. A control-plane number is the time that the platform adds (mock model); an inference number is the time of a real model on one machine ([docs/limits.md](docs/limits.md#two-kinds-of-numbers)). They depend on the machine: the numbers below are for one machine and are not a promise.

| Measurement | Kind | n | p50 | p95 | Machine |
|---|---|---|---|---|---|
| Latency that the gateway adds (mock model) | control plane | 200 | 3.0 ms | 3.9 ms | WSL2, Docker Desktop: 8 CPUs, 7.7 GB RAM; 2026-12-15 |

## Build architecture: one shared Python image

studio-core and the five labs run from one image, `evenbeam-python`. The build installs `evenbeam-sdk`, the labs and `evenbeam` from GitHub one time.

```mermaid
flowchart TB
    subgraph Build["docker compose build (once)"]
        Common["git+https://github.com/.../evenbeam-sdk"] --> Image
        Labs["rag / promptops / schema / review / memory<br/>(git+https, INCLUDE_LABS build-arg)"] --> Image
        Studio["git+https://github.com/.../evenbeam<br/>(--no-deps, needs labs already installed)"] --> Image
        Image["🐳 evenbeam-python:latest<br/>one image, one site-packages"]
    end

    Image --> C1["studio-core<br/>APP_MODULE=evenbeam.app:app"]
    Image --> C2["rag-lab<br/>APP_MODULE=rag_benchmark_lab.api:app"]
    Image --> C3["promptops-lab<br/>APP_MODULE=promptops_lab.api:app"]
    Image --> C4["schema-lab<br/>APP_MODULE=schema_lab.api:app"]
    Image --> C5["review-lab<br/>APP_MODULE=review_lab.api:app"]
    Image --> C6["memory-lab<br/>APP_MODULE=memory_lab.api:app"]
```

`entrypoint.sh` reads `APP_MODULE` and runs `uvicorn $APP_MODULE --host 0.0.0.0 --port 8000`. Only this variable is different in the six containers.

**Labs in the image.** `Dockerfile.python-services` takes an `INCLUDE_LABS` build-arg (comma-separated: `rag,promptops,schema,review,memory`). Remove a lab from the list for a smaller image. studio-core calls the labs over HTTP and does not need them in its image. `GIT_REF` sets the branch of all repositories.

```bash
docker compose build --build-arg GIT_REF=main --build-arg INCLUDE_LABS="rag,schema"
```

**Test a pull request.** `STUDIO_REF` and `STUDIO_UI_REF` select a branch of evenbeam and of evenbeam-ui. `REPO_REFS` selects branches of the other repositories, as `repository=branch` pairs with commas. A repository that is not in the list stays on `GIT_REF` (`main`).

```bash
export STUDIO_REF=<studio branch> STUDIO_UI_REF=<ui branch>
export REPO_REFS="evenbeam-schema=<branch>,evenbeam-sdk=<branch>"
make build
make up
```

`make build` reads the head commit of each branch first. A new commit on a branch builds again; a branch without new commits comes from the build cache.

Then open `http://localhost:5173`.

## Extension points

| Need | What changes |
|---|---|
| Test your own fine-tuned model | `ollama create` in the stack's Ollama: see [docs/own-model.md](docs/own-model.md). |
| Use Ollama on the host | In the app: **Operate > Providers > Ollama**. On Linux, start Ollama with `OLLAMA_HOST=0.0.0.0`. |
| Use a remote provider | In the app: **Operate > Providers**, enter the key and allow the provider. For a stack without Ollama, use `docker-compose.groq.yml`. Prompts and answers then leave the machine. |
| Add a monitoring tool | Add a service on `evenbeam_net`. |

## Roadmap

The order after v1.0.0. Each phase adds only the items below. After the Lab Creator phase, the project gets maintenance only: fixes, security, dependencies, performance, tests and documents.

| Phase | Contents |
|---|---|
| S1: upload quarantine | An uploaded PDF or binary file goes first to a read-only quarantine. A scanner container without network access (ClamAV, file kind, size, archive ratio) examines it. A clean file goes to the asset store. Audit entries `asset.quarantined`, `asset.released`, `asset.rejected`. |
| 1.5: trust in the gate | Judge validation (a small human-labelled set; a warning below an agreement limit). Golden-set quality report (categories, difficulty, duplicate rows). Hardware data in each gate (GPU, VRAM, CPU, RAM, OS, quantization, warm-up). Robustness: the same gate does not start two times, a circuit breaker in the gateway, a retry does not count quota two times. A nightly FAIL opens a GitHub issue; a gate comments on a pull request; release freeze for each project; metric trends of an agent; `evenbeam dataset add`; a signed record of each release (attestation). |
| LC: Lab Creator | A template repository for your own lab (FastAPI, gateway client, `lab.yaml` manifest, Dockerfile, compose profile, tests). studio-core reads the labs and their Workflow Studio nodes from the manifests. Gates also check continuous metrics (MAE, RMSE, sMAPE, MASE). The first example is a time-series forecasting lab in its own repository. |

Not planned: live monitoring of production traffic, single sign-on, a Kubernetes chart. See [docs/limits.md](docs/limits.md).

## License

Evenbeam is licensed under the Apache License 2.0. Versions released before 2026-12-21 were published under the MIT License. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

The stack also runs software and models with their own licenses. Read them before you use the stack in a company.

| Part | License |
|---|---|
| Ollama, ChromaDB, Valkey, Prometheus | MIT, Apache 2.0, BSD 3-Clause, Apache 2.0 |
| PostgreSQL, MLflow | PostgreSQL License, Apache 2.0 |
| Grafana (monitoring profile) | AGPL 3.0 |
| llama3.2:3b (demo model) | Llama 3.2 Community License: it has an acceptable use policy and conditions for large companies |
| The ChromaDB embedding model (all-MiniLM-L6-v2) | Apache 2.0 |
| Groq models (optional) | The model license and the Groq terms of service. Prompts and answers go to api.groq.com. |

Your own models, datasets and corpora keep their licenses. The platform does not check them.
