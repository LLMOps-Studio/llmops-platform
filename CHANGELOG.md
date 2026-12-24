# Changelog

## 1.0.1 (2026-12-24)

### Added
- `make backup` and `make restore FROM=<folder>`: a copy of the databases and the uploaded files. CI makes a copy and puts it back.
- `make admin-password NAME=<username>`: a new password for an admin who cannot sign in.
- README: how to make a backup, update and go back to the old version.

### Changed
- `make clean` asks before it deletes the data. `CONFIRM=yes` skips the question.

## 1.0.0 (2026-12-22)

### Added
- GitHub workflow **Release images**: a tag `vX.Y.Z` builds the Python, gateway and UI images from the same tag of each repository and pushes them to GHCR (`vX.Y.Z` and `latest`).
- `make pull`. `make up` pulls the release images first (`EVENBEAM_VERSION`, default `latest`); `PULL=0` keeps the local images.
- Groq mode of `scripts/e2e.sh`: the specs give their gates a small set (`E2E_GATE_ROWS`, default 10), so a run fits the free daily limits.

### Changed
- Renamed to Evenbeam: the repository is `evenbeam-platform` (was `llmops-platform`). The images are `ghcr.io/evenbeam/evenbeam-python`, `evenbeam-gateway` and `evenbeam-ui`; the network is `evenbeam_net`; the containers start with `evenbeam_`. `EVENBEAM_VERSION`, `EVENBEAM_SUBNET` and `EVENBEAM_DYNAMIC_RANGE` replace the `LLMOPS_` names. The old names still work until v2.0.0 and `make` gives a warning (`scripts/test_old_names.sh` checks this). The Compose project name is `evenbeam` in every folder, so the volumes are `evenbeam_*`. An old stack has `llmops-platform_*` volumes: to keep them, set `COMPOSE_PROJECT_NAME=llmops-platform` in `.env`.
- The default image names are the GHCR names. Images that `make build` made before have the old names (`llmops-platform-python`, `llmops-gateway:local`): build again, or set `PYTHON_IMAGE` and `GATEWAY_IMAGE`.
- The ChromaDB embedding model is in the Python image, so the RAG and memory labs do not download it at the first call.
- Groq mode: the gateway does not wait for the Ollama service, which does not run.
- `make keys` writes only the secret files that do not exist.
- README: the current stack and architecture, without the old history.

### Security
- The Postgres superuser and the Grafana admin get random passwords (`secrets/postgres.env`, `secrets/grafana.env`) from `make keys`. Before, the compose file had fixed passwords. A Postgres volume from before this change: run `make postgres-password` one time.
- Ollama, ChromaDB, MLflow, the labs, Prometheus and Grafana listen only on `127.0.0.1`. `DEV_PORTS_BIND=0.0.0.0` opens them to the network.

## 0.4.0 (Stage 4: fleet, run queue and project quotas)

### Added
- `make demo FLEET=N` (`STUDIO_DEMO_FLEET`): N agents with one gate each, on the mock model, through the normal API and the run queue.
- `STUDIO_MAX_RUNNING` and `STUDIO_MAX_RUNNING_PER_PROJECT` in docker-compose: the limits of the run queue.
- `scripts/e2e.sh spec stage4` (`make e2e-spec SPEC=stage4`): the nightly check (S10, S15, S16), the run queue and the project quota. `make e2e` runs it after stage3.

## 0.3.0 (Stage 3: teams, projects and project roles)

### Added
- `scripts/e2e.sh spec stage3` (`make e2e-spec SPEC=stage3`): the team scenarios S3, S5, S8, S11, S12, S17, S19 and S20. `make e2e` runs it after stage2.
- `scripts/e2e.sh` runs one spec at a time (`up`, `spec NAME...`, `down`) and can use Groq (`E2E_MODEL=groq-...`). The free Groq plan has 100 requests a day for each model; a full real-model run is larger.
- Demo data: the Knowledge team, four more projects and the personas.

### Changed
- README: close the lab ports in production; studio-core checks the lab calls.

## 0.2.0 (Stage 2: one person, more projects and agents)

### Added
- `make e2e` (`scripts/e2e.sh`): the Playwright specs one time on a new test stack of its own, then the test stack is removed. The volumes of your stack do not change.
- GitHub workflow **E2E**: the same script with the mock model. It starts by hand only.
- `scripts/benchmark.py`: the latency that the gateway adds, and the duration of a gate. Results in the README.
- README screenshots (`docs/images/`).
- Demo steps 11 to 13: a second project, the datasets of an agent, golden set rows from a trace file (`docs/samples/langfuse-traces.json`).

### Changed
- `PYTHON_IMAGE` and `GATEWAY_IMAGE` set the image names, so a test stack does not replace the images of your stack.

## 0.1.0 (Stage 1: one person, one agent)

### Added
- Compose profiles: ollama, lab-prompt, lab-schema, lab-review, lab-memory, lab-rag, mlflow, monitoring. Core services always run.
- `make configure` (shows RAM and GPU, writes `COMPOSE_PROFILES`), `make up STACK=...`, `make up-lite`, `make up-full`.
- Volumes for uploads and the gateway state. A gateway admin key for studio-core only.
- `make smoke` skips services that do not run.
- Docs: the demo script with the new steps; your own model in Ollama (`docs/own-model.md`).

### Changed
- `make build` reads the head commit of each branch, so a new commit does not come from the cache.

### Fixed
- The labs and studio-core use the demo model (`DEMO_MODEL`, the model that `make demo` pulls) when a call names no model. Before, they used `phi3:latest`, which the stack does not pull.
- The `MLFLOW_TRACKING_URI` of `.env` (for labs on the host) no longer goes into the containers.
