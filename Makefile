# =============================================================================
# LLMOps Platform Orchestration
# =============================================================================

.PHONY: up down clean logs smoke

# Start the full stack (infrastructure, labs, Studio, UI, monitoring)
up:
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
