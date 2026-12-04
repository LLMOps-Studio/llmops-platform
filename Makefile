# =============================================================================
# LLMOps Platform Orchestration
# =============================================================================

.PHONY: up down clean logs smoke keys egress-test studio-db

# Create the gateway API keys and the stack secrets (does nothing when they exist)
keys:
	python3 scripts/gateway_keys.py
	python3 scripts/stack_secrets.py

# Create the studio database and role in a Postgres volume that existed
# before studio-core used Postgres (a new volume gets them at first start)
studio-db: keys
	docker compose up -d postgres
	docker compose exec -T postgres sh /docker-entrypoint-initdb.d/10-studio.sh

# Start the full stack (gateway, infrastructure, labs, Studio, UI, monitoring)
up: keys
	docker compose up -d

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
