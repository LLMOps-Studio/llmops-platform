# =============================================================================
# LLMOps Platform Orchestration
# =============================================================================

.PHONY: up down clean logs smoke keys egress-test studio-db demo up-groq demo-groq build

# The model of the demo agent versions (studio demo data)
DEMO_MODEL ?= llama3.2:3b
# The gateway alias of the Groq model for up-groq and demo-groq
GROQ_MODEL ?= groq-qwen3.8-27b

# Create the gateway API keys and the stack secrets (does nothing when they exist)
keys:
	python3 scripts/gateway_keys.py
	python3 scripts/stack_secrets.py

# Create the studio database and role in a Postgres volume that existed
# before studio-core used Postgres (a new volume gets them at first start)
studio-db: keys
	docker compose up -d postgres
	docker compose exec -T postgres sh /docker-entrypoint-initdb.d/10-studio.sh

# Build the images from GitHub. STUDIO_REF, STUDIO_UI_REF, GATEWAY_REF and
# REPO_REFS select branches; a new commit on any of them is built, not
# taken from the build cache.
build:
	REPO_HEADS=$$(sh scripts/repo_heads.sh) docker compose build

# Start the full stack (gateway, infrastructure, labs, Studio, UI, monitoring)
up: keys
	docker compose up -d

# Pull the demo model and load the sample data: team "support", a lead
# (lena), a viewer (vic) and refund-bot v1/v2. Safe to run again.
demo:
	docker compose exec -T ollama ollama pull $(DEMO_MODEL)
	./scripts/wait_for.sh http://localhost:8000/health 300
	docker compose exec -T studio-core python -m llmops_studio.demo
	@echo "Demo users: lena (lead) and vic (viewer). Password: STUDIO_DEMO_PASSWORD, default demo-password-1."

# Start the stack for a Groq model: remote calls go to api.groq.com only,
# the default and judge model is GROQ_MODEL and the local Ollama does not
# run (docker-compose.groq.yml). Needs GROQ_API_KEY in .env (free key:
# https://console.groq.com/keys).
up-groq: keys
	@grep -q '^GROQ_API_KEY=.' .env || { echo "Set GROQ_API_KEY in .env first." >&2; exit 1; }
	GROQ_MODEL=$(GROQ_MODEL) docker compose -f docker-compose.yml -f docker-compose.groq.yml up -d
	docker compose stop ollama

# The demo data with the Groq model (no model download)
demo-groq:
	./scripts/wait_for.sh http://localhost:8000/health 300
	docker compose exec -T -e STUDIO_DEMO_MODEL=$(GROQ_MODEL) studio-core python -m llmops_studio.demo
	@echo "Demo versions use $(GROQ_MODEL). E2E: E2E_MODEL=$(GROQ_MODEL)"

# Stop and remove all containers
down:
	docker compose down

# Stop and remove all containers and local volumes
clean:
	docker compose down -v

# Follow the logs of all services
logs:
	docker compose logs -f --tail=100

# Check every service end to end
smoke:
	./scripts/smoke_test.sh

# Run the stack on a network without internet access and prove it still works
egress-test:
	./scripts/egress_test.sh
