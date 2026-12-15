# Changelog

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
