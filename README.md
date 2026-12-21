<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/evenbeam/evenbeam/main/docs/brand/evenbeam-logo-dark.svg">
    <img alt="Evenbeam" src="https://raw.githubusercontent.com/evenbeam/evenbeam/main/docs/brand/evenbeam-logo.svg" height="72">
  </picture>
</p>

# evenbeam-platform

> Part of **[Evenbeam](https://github.com/evenbeam/evenbeam)**: open-source platform to build, evaluate and safely ship LLM agents.

_Formerly llmops-platform._

**The single shared infrastructure layer for the entire Evenbeam labs ecosystem.**

![Status](https://img.shields.io/badge/Status-Active-brightgreen)
![Infra](https://img.shields.io/badge/Infra-Docker_Compose-2496ED?logo=docker&logoColor=white)

---

> Read [docs/limits.md](docs/limits.md) before you use the platform for a decision: what v1 does not do, and what its numbers do not show.

## Recent Updates

- **2026-12: release (Stage 5).** `make up` pulls the release images from GHCR. [docs/quickstart.md](docs/quickstart.md) runs a first gate in 10 minutes. [docs/limits.md](docs/limits.md) tells what v1 does not do. studio-core refuses uploads with archives, programs, pickles and PDF files with active content.
- **2026-12: fleet (Stage 4).** studio-core starts runs from a queue. `STUDIO_MAX_RUNNING` (default 4) sets the runs of the whole stack at one time, and `STUDIO_MAX_RUNNING_PER_PROJECT` (default 2) sets the runs of one project. The admin can set a daily limit of model requests and tokens for each project. Each night studio-core checks the production versions again, and runs a gate only when an input changed. `make demo FLEET=100` also loads 100 agents with a gate each, on the mock model.
- **2026-12: teams (Stage 3).** Each team project has its members and project roles (viewer, reviewer, engineer, lead). The admin sets the projects that can use each provider. The lab pages call the labs through studio-core, which checks the role and the provider. `make demo` also loads a second team (Knowledge), four more projects and the personas of the team scenarios.
- **2026-12: demo.** `make demo` pulls llama3.2:3b and loads sample data: a team, a lead, a viewer and an agent with a weak (v1) and a good (v2) version. [docs/demo.md](docs/demo.md) is a 15-minute script of the full product. `REPO_REFS` builds any repository from a branch. promptops-lab and memory-lab keep their data in volumes.
- **All LLM calls go through [evenbeam-gateway](https://github.com/evenbeam/evenbeam-gateway).** Every lab and studio-core has its own API key (`make keys`), so p50/p95 latency, tokens and 429s are visible per service in Prometheus. `EGRESS_MODE=local-only` (default) blocks remote providers. `make egress-test` runs the stack on a network without internet access and checks that every service still operates.
- Telemetry is off in every image: Python libraries, MLflow and Grafana send no usage data.
- GPU passthrough (`deploy.resources.reservations.devices`) added to the Ollama service; ChromaDB's port standardized to `8000` across the whole ecosystem.
- Postgres (MLflow backend), Prometheus and Grafana start with the rest of the stack; Grafana listens on host port `3001` so it does not collide with the Vite dev server on `3000`.
- `studio-core` + `studio-ui` (Evenbeam, the DAG-based evaluation engine and its React frontend) are now first-class services in this compose file, alongside the five independent labs.
- Fixed a set of Docker build issues that previously made `docker compose up` fail or hang: broken sibling-package dependency resolution, wrong `uvicorn` entrypoints, host/container port mismatches, and a missing `.dockerignore` on the UI (was shipping a 300MB `node_modules` into every build context).
- **Removed micromamba/conda-forge entirely** from all six Python services. Every lab's `environment.yml` was installing a full conda-forge `numpy/pandas/scipy/pyarrow/faiss-cpu` stack (~2-2.5GB of BLAS/LAPACK-heavy packages) that was either completely unused (`scipy`, `faiss-cpu` — zero imports anywhere in the codebase) or a redundant duplicate of packages already correctly declared as pip dependencies in `pyproject.toml`. Every service now builds on plain `python:3.11-slim` + `pip install .`, cutting per-image size roughly in half and removing the slow conda solver step from every build.
- **Collapsed six per-service images into one shared `evenbeam-python` image.** Building `studio-core`, `rag-lab`, `promptops-lab`, `schema-lab`, `review-lab`, and `memory-lab` as six independent Docker builds meant re-resolving and re-downloading the same heavy stack (`chromadb`, `mlflow`, `langchain`, `langgraph`) six times — ~3GB per image, none of it shared. `Dockerfile.python-services` now installs `evenbeam-sdk` + every lab + `evenbeam` into one image via `pip install git+https://...` (no monorepo `COPY`, no local build context dependency at all), and docker-compose runs all six containers off that single built image, each started with a different `APP_MODULE` env var via `entrypoint.sh`. `studio-ui` remains its own separate image, unchanged. See [Build Architecture](#build-architecture-one-shared-python-image) below.

---

## Why this repo exists

If every laboratory in the Evenbeam labs series (RAG Benchmark, PromptOps, Schema, Review, Memory) spun up its own Ollama/Chroma/MLflow instance, running them on a single machine (in this project's case: a 4GB-VRAM GPU + 16GB RAM) would hit two unavoidable problems:

1. **VRAM contention** — two Ollama containers can't share 4GB of VRAM at once.
2. **Port/config drift** — if every lab writes its own `docker-compose.yml`, inconsistencies creep in (this project's Chroma was at one point mapped to two different ports in two different labs).

This repo removes that problem with a **single composition**: every lab and the Studio engine connect to the same Ollama, the same Chroma, the same MLflow. Each lab still lives in its own repository (for independent portfolio visibility and independent deployability) — this repo only owns the shared infrastructure and the aggregating compose file.

---

## Architecture

```mermaid
flowchart TB
    subgraph Platform["🧱 evenbeam-platform (this repo)"]
        direction TB
        Ollama["🦙 Ollama<br/>:11435→11434<br/>LLM inference"]
        Chroma["🗂️ ChromaDB<br/>:8088→8000<br/>Vector store"]
        MLflow["📊 MLflow<br/>:5000<br/>Experiment tracking"]
        subgraph Monitoring["Monitoring"]
            Postgres["🐘 Postgres<br/>:5432"]
            Prometheus["📈 Prometheus<br/>:9090"]
            Grafana["📉 Grafana<br/>:3001"]
        end
    end

    subgraph Studio["Evenbeam"]
        Core["⚙️ studio-core :8000<br/>DAG execution engine"]
        UI["🖥️ studio-ui :5173<br/>React Flow canvas"]
        UI --> Core
    end

    subgraph Labs["Independent Lab Repositories"]
        RAG["RAG Benchmark Lab :8002"]
        Prompt["PromptOps Lab :8003"]
        Schema["Schema Lab :8004"]
        Review["Review Lab :8005"]
        Memory["Memory Lab :8006"]
    end

    Core -->|"in-process import"| RAG
    Core -->|"in-process import"| Prompt
    Core -->|"in-process import"| Schema
    Core -->|"HTTP"| Review
    Core -->|"HTTP"| Memory

    RAG -->|"OllamaClient / ChromaClient / MLflowLogger<br/>(via evenbeam-sdk)"| Ollama
    RAG --> Chroma
    RAG --> MLflow
    Prompt --> Ollama
    Prompt --> MLflow
    Schema --> Ollama
    Review --> Ollama
    Memory --> Ollama
    Memory --> Chroma

    style Platform fill:#1e293b,stroke:#3B82F6,color:#fff
    style Studio fill:#1e293b,stroke:#22c55e,color:#fff
    style Monitoring fill:#0f172a,stroke:#64748b,color:#fff
    style Labs fill:#1e293b,stroke:#8B5CF6,color:#fff
```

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

`make up` also stops the services of the profiles that you did not select. The UI hides a lab that does not run, and a run that needs it gets a clear error. `make configure` changes only the `COMPOSE_PROFILES` line of `.env`.

---

## Fixed Port Contract

This table is the **single reference for the whole ecosystem** — every lab's own README and `.env.example` should match these values.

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


The lab ports (`8002` to `8006`) are open for development. A direct call to a lab does not go through the role and provider checks of studio-core. Close these ports in production.

---

## Quick Start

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
| `secrets/postgres-studio.env` | The password of the `studio` database role. |
| `secrets/review-lab.env` | The GitHub webhook secret of review-lab. |
| `gateway/keys/studio-admin.env` | The gateway admin key of studio-core, for the Providers page (key status, egress allowlist). `make keys` adds it to an existing key set and does not change the other keys. |

The script does not replace files that exist. Postgres creates the `studio` database when its volume is new. If your Postgres volume existed before this change, run `make studio-db` one time.

### Demo

```bash
make demo
```

`make demo` pulls `DEMO_MODEL` (default `llama3.2:3b`) into the stack's Ollama and loads the sample data through the studio API. You can run it again: it does not add items twice. The demo users are `lena` (lead) and `vic` (viewer). The team scenarios also use `can`, `ece`, `murat`, `ali`, `okan` (Support) and `ayse`, `burak` (Knowledge). Their password is `STUDIO_DEMO_PASSWORD` (default `demo-password-1`). Use these users only for a local demo. Follow [docs/demo.md](docs/demo.md) for the script.

`make demo FLEET=100` also loads a fleet: 100 agents in the demo projects, each with one version and one gate. The gates use the `mock` model and go through the normal API and the run queue, so they show the real queue and fleet pages. The default is `FLEET=0`.

`make smoke` signs in as the studio admin and runs a release gate on the mock model. The gate goes through studio-core, Postgres, Valkey, the Celery worker and the gateway.

This single command brings up Ollama, ChromaDB, MLflow, Studio Core + UI, and all five labs. The first build pulls and installs `evenbeam-sdk` + every lab + `evenbeam` from GitHub **once**, into one shared image (`evenbeam-python`) — `studio-core` and the five lab services all reuse it, so it's one heavy dependency resolution, not six. Subsequent builds are cached at the Docker layer level.

---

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

## Build Architecture: One Shared Python Image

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

`entrypoint.sh` reads `APP_MODULE` and runs `uvicorn $APP_MODULE --host 0.0.0.0 --port 8000` — that env var is the only thing that differs between the six containers below the infra level.

**Selecting which labs get built in:** `Dockerfile.python-services` takes an `INCLUDE_LABS` build-arg (comma-separated: `rag,promptops,schema,review,memory`). Remove a lab from the list for a smaller image. studio-core calls the labs over HTTP and does not need them in its image. `GIT_REF` sets the branch of all repositories.

```bash
docker compose build --build-arg GIT_REF=main --build-arg INCLUDE_LABS="rag,schema"
```

**Test a pull request:** `STUDIO_REF` and `STUDIO_UI_REF` select a branch of evenbeam and of evenbeam-ui. `REPO_REFS` selects branches of the other repositories, as `repository=branch` pairs with commas. A repository that is not in the list stays on `GIT_REF` (`main`).

```bash
export STUDIO_REF=<studio branch> STUDIO_UI_REF=<ui branch>
export REPO_REFS="evenbeam-schema=<branch>,evenbeam-sdk=<branch>"
make build
make up
```

`make build` reads the head commit of each branch first. A new commit on a branch builds again; a branch without new commits comes from the build cache.

Verify core services are healthy:

```bash
curl http://localhost:11435/api/tags          # Ollama
curl http://localhost:8088/api/v2/heartbeat   # Chroma
curl http://localhost:5000/health             # MLflow
curl http://localhost:8000/health             # Studio Core
```

Pull a model (first-time setup):

```bash
curl http://localhost:11435/api/pull -d '{"name": "phi3:latest"}'
```

Then open `http://localhost:5173` for the Studio canvas, or hit any lab's port directly (see the table above) for its standalone API.

---

## Extension Points

| Need | What changes |
|---|---|
| Move to Kubernetes | Replace `docker-compose.yml` with `k3s` manifests — service topology stays the same |
| Add a monitoring tool | Add a service on `evenbeam_net`; network topology is unaffected |
| Test your own fine-tuned model | `ollama create` in the stack's Ollama: see [docs/own-model.md](docs/own-model.md) |
| Multi-GPU / remote inference | Change the `OLLAMA_HOST` env var — every lab picks up the new address automatically |

---

## Roadmap

The order after v1.0.0. Each phase adds only the items below. After Faz LC, the project gets maintenance only: fixes, security, dependencies, performance, tests and documents.

| Phase | Contents |
|---|---|
| Faz S1: upload quarantine | An uploaded PDF or binary file goes first to a read-only quarantine. A scanner container without network access (ClamAV, file kind, size, archive ratio) examines it. A clean file goes to the asset store. Audit entries `asset.quarantined`, `asset.released`, `asset.rejected`. |
| Faz 1.5: trust in the gate | Judge validation (a small human-labelled set; a warning below an agreement limit). Golden-set quality report (categories, difficulty, duplicate rows). Hardware data in each gate (GPU, VRAM, CPU, RAM, OS, quantization, warm-up). Robustness: the same gate does not start two times, a circuit breaker in the gateway, a retry does not count quota two times. A nightly FAIL opens a GitHub issue; a gate comments on a pull request; release freeze for each project; metric trends of an agent; `evenbeam dataset add`; a signed record of each release (attestation). |
| Faz LC: Lab Creator | A template repository for your own lab (FastAPI, gateway client, `lab.yaml` manifest, Dockerfile, compose profile, tests). studio-core reads the labs and their Workflow Studio nodes from the manifests. Gates also check continuous metrics (MAE, RMSE, sMAPE, MASE). The first example is a time-series forecasting lab in its own repository. |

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
