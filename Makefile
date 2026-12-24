# =============================================================================
# Evenbeam platform Orchestration
# =============================================================================

.PHONY: backup restore admin-password postgres-password up up-lite up-full pull configure down clean logs smoke keys egress-test studio-db demo up-groq demo-groq build e2e e2e-up e2e-spec e2e-down

# The model of the demo agent versions (studio demo data)
DEMO_MODEL ?= llama3.2:3b
# The default model of the labs and studio-core (docker-compose.yml).
export DEMO_MODEL
# make demo FLEET=100: also 100 fleet agents, each with one gate on the
# gateway's mock model (no model cost); the studio queue runs the gates.
# 1: `make up` pulls the release images first; 0: it uses the local images.
PULL ?= 1
FLEET ?= 0
# The gateway alias of the Groq model for up-groq and demo-groq
GROQ_MODEL ?= groq-qwen3.8-27b

# Compose profiles (docker-compose.yml): the core services always run.
PROFILES_FULL := ollama,lab-prompt,lab-schema,lab-review,lab-memory,lab-rag,mlflow,monitoring
PROFILES_LITE := core,ollama,lab-prompt
comma := ,
empty :=
space := $(empty) $(empty)
# STACK="ollama lab-prompt" selects the profiles. Without STACK: the
# COMPOSE_PROFILES line of .env (make configure), else all profiles.
PROFILES = $(or $(subst $(space),$(comma),$(strip $(STACK))),$(shell sed -n 's/^COMPOSE_PROFILES=//p' .env 2>/dev/null | tail -n 1),$(PROFILES_FULL))
# The old LLMOPS_VERSION, LLMOPS_SUBNET and LLMOPS_DYNAMIC_RANGE names still
# work until v2.0.0: docker-compose.yml falls back to them. make gives one
# warning when the shell or .env sets an old name.
OLD_NAMES := $(foreach v,VERSION SUBNET DYNAMIC_RANGE,$(if $(or $(LLMOPS_$(v)),$(shell sed -n 's/^LLMOPS_$(v)=.//p' .env 2>/dev/null)),LLMOPS_$(v)))
ifeq ($(MAKELEVEL),0)
ifneq ($(strip $(OLD_NAMES)),)
$(warning $(strip $(OLD_NAMES)): this name is deprecated. Use the EVENBEAM_ name. The old name stops working in v2.0.0.)
endif
endif
# The same profiles without the local Ollama (Groq mode)
PROFILES_GROQ = $(or $(subst $(space),$(comma),$(strip $(filter-out ollama,$(subst $(comma),$(space),$(PROFILES))))),core)

# Create the gateway API keys and the stack secrets (does nothing when they exist)
keys:
	python3 scripts/gateway_keys.py
	python3 scripts/stack_secrets.py

# Create the studio database and role in a Postgres volume that existed
# before studio-core used Postgres (a new volume gets them at first start)
studio-db: keys
	docker compose up -d postgres
	docker compose exec -T postgres sh /docker-entrypoint-initdb.d/10-studio.sh

# Set the random Postgres superuser password (secrets/postgres.env) in a
# Postgres volume made with the old fixed password. Run once after an update.
postgres-password: keys
	docker compose up -d postgres
	echo "ALTER ROLE mlflow PASSWORD :'pw';" | docker compose exec -T postgres sh -c 'psql -q -U mlflow -d mlflow -v pw="$$POSTGRES_PASSWORD"'

# Pull the release images from GHCR (EVENBEAM_VERSION, default latest).
# `make up` pulls first too; PULL=0 keeps the images that `make build` made.
pull:
	COMPOSE_PROFILES=$(PROFILES_FULL) docker compose pull --ignore-pull-failures

# Build the images from GitHub. STUDIO_REF, STUDIO_UI_REF, GATEWAY_REF and
# REPO_REFS select branches; a new commit on any of them is built, not
# taken from the build cache.
build:
	REPO_HEADS=$$(sh scripts/repo_heads.sh) STUDIO_HEAD=$$(sh scripts/repo_heads.sh studio) COMPOSE_PROFILES=$(PROFILES_FULL) docker compose build

# Choose the profiles for this computer (shows RAM and GPU) and write
# COMPOSE_PROFILES to .env. Other lines of .env do not change.
configure:
	python3 scripts/configure.py

# Start the stack with PROFILES (see above)
up: keys
	STACK_PULL=$(PULL) sh scripts/stack_up.sh "$(PROFILES)"

# Core, Ollama and the prompt lab: about 4 GB of RAM plus the model
up-lite: keys
	STACK_PULL=$(PULL) sh scripts/stack_up.sh "$(PROFILES_LITE)"

# Every service: labs, MLflow and monitoring
up-full: keys
	STACK_PULL=$(PULL) sh scripts/stack_up.sh "$(PROFILES_FULL)"

# Pull the demo model and load the sample data: team "support", a lead
# (lena), a viewer (vic) and refund-bot v1/v2. Safe to run again.
demo:
	docker compose exec -T ollama ollama pull $(DEMO_MODEL)
	./scripts/wait_for.sh http://localhost:8000/health 300
	docker compose exec -T -e STUDIO_DEMO_FLEET=$(FLEET) studio-core python -m evenbeam.demo
	@echo "Demo users: lena (lead) and vic (viewer). Password: STUDIO_DEMO_PASSWORD, default demo-password-1."

# Start the stack for a Groq model: remote calls go to api.groq.com only,
# the default and judge model is GROQ_MODEL and the local Ollama does not
# run (docker-compose.groq.yml). Needs GROQ_API_KEY in .env (free key:
# https://console.groq.com/keys).
up-groq: keys
	@grep -q '^GROQ_API_KEY=.' .env || { echo "Set GROQ_API_KEY in .env first." >&2; exit 1; }
	STACK_PULL=$(PULL) GROQ_MODEL=$(GROQ_MODEL) sh scripts/stack_up.sh "$(PROFILES_GROQ)" -f docker-compose.yml -f docker-compose.groq.yml

# The demo data with the Groq model (no model download)
demo-groq:
	./scripts/wait_for.sh http://localhost:8000/health 300
	docker compose exec -T -e STUDIO_DEMO_MODEL=$(GROQ_MODEL) -e STUDIO_DEMO_FLEET=$(FLEET) studio-core python -m evenbeam.demo
	@echo "Demo versions use $(GROQ_MODEL). E2E: E2E_MODEL=$(GROQ_MODEL)"

# Stop and remove all containers
down:
	COMPOSE_PROFILES=$(PROFILES_FULL) docker compose down

# Copy the databases and the uploaded files to backups/<date>. TO=<folder>
# selects another folder. Run it before an update.
backup:
	sh scripts/backup.sh save $(TO)

# Put a copy back: make restore FROM=backups/<date>
restore:
	@[ -n "$(FROM)" ] || { echo "Usage: make restore FROM=backups/<date>" >&2; exit 1; }
	CONFIRM="$(CONFIRM)" sh scripts/backup.sh restore "$(FROM)"

# Set a new password for an admin who cannot sign in: make admin-password
# NAME=<username> (default admin). It asks for the password.
NAME ?= admin
admin-password:
	@printf 'New password for %s (12 characters or more): ' "$(NAME)"; \
	trap 'stty echo 2>/dev/null' EXIT INT TERM; stty -echo 2>/dev/null; IFS= read -r password; stty echo 2>/dev/null; echo; \
	printf '%s\n' "$$password" | docker compose exec -T studio-core python -m evenbeam.auth.reset "$(NAME)"

# Remove all containers and ALL DATA of the stack: agents, gates, users,
# datasets, models. It asks first; CONFIRM=yes skips the question.
clean:
	@if [ "$(CONFIRM)" != "yes" ]; then \
	  echo "This deletes all data of the stack: agents, gates, users, datasets and models."; \
	  echo "make down stops the stack and keeps the data. make backup makes a copy."; \
	  printf 'Type "delete" to go on: '; read -r answer; \
	  [ "$$answer" = "delete" ] || { echo "Nothing was deleted."; exit 1; }; \
	fi
	COMPOSE_PROFILES=$(PROFILES_FULL) docker compose down -v

# Follow the logs of all services
logs:
	docker compose logs -f --tail=100

# Check every service end to end
smoke:
	./scripts/smoke_test.sh

# Run the stack on a network without internet access and prove it still works
egress-test:
	./scripts/egress_test.sh

# The Playwright e2e on a new test stack of its own (see scripts/e2e.sh).
# Your stack must be stopped; its volumes do not change.
e2e:
	./scripts/e2e.sh

# The same in parts: a test stack that stays, one spec at a time, removal.
# SPEC: demo (first), acceptance, stage2, screenshots, clips, benchmark.
# E2E_MODEL=$(GROQ_MODEL) runs the models on Groq instead of this machine.
e2e-up:
	./scripts/e2e.sh up

e2e-spec:
	./scripts/e2e.sh spec $(SPEC)

e2e-down:
	./scripts/e2e.sh down
