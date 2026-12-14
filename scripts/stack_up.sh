#!/usr/bin/env sh
# Start the stack with a set of compose profiles and stop the services of
# the other profiles.
#
# Usage: scripts/stack_up.sh <profiles> [docker compose file options]
#   profiles: comma-separated, e.g. "core,ollama,lab-prompt". "core" has
#   no services of its own: the core services always run.
#
# Without the mlflow profile, the labs write their MLflow runs to a folder
# in their container, so they do not wait for a server that does not run.
set -eu
PROFILES="$1"
shift
ALL="ollama,lab-prompt,lab-schema,lab-review,lab-memory,lab-rag,mlflow,monitoring"

case ",$PROFILES," in
  *,mlflow,*) ;;
  *) export MLFLOW_TRACKING_URI="${MLFLOW_TRACKING_URI:-file:///tmp/mlruns}" ;;
esac

echo "Profiles: $PROFILES"
COMPOSE_PROFILES="$PROFILES" docker compose "$@" up -d

# Services of a profile that is not selected now, but may run from before.
wanted=$(COMPOSE_PROFILES="$PROFILES" docker compose "$@" config --services | sort)
every=$(COMPOSE_PROFILES="$ALL" docker compose "$@" config --services | sort)
others=$(printf '%s\n' "$every" | grep -vxF "$wanted" || true)
if [ -n "$others" ]; then
  # shellcheck disable=SC2086
  COMPOSE_PROFILES="$ALL" docker compose "$@" stop $others
fi
