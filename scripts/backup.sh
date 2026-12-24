#!/usr/bin/env sh
# Copy the data of the stack to a folder, or put a copy back.
#
# Usage: scripts/backup.sh save [folder]     default: backups/<date>
#        scripts/backup.sh restore <folder>
#
# A copy has the two databases (studio, mlflow) and the uploaded files.
# secrets/ and gateway/keys/ are not in it: keep them in a safe place, a
# restore on another computer needs them.
set -eu

# Reads the files in the container that holds the volume.
files() { docker compose run --rm --no-deps -T --entrypoint tar studio-core "$@"; }
database() { docker compose exec -T postgres "$@"; }

start_postgres() {
  docker compose up -d postgres
  tries=0
  until database pg_isready -q -U mlflow; do
    tries=$((tries + 1))
    [ "$tries" -lt 30 ] || { echo "Postgres does not answer." >&2; exit 1; }
    sleep 1
  done
}

save() {
  folder="$1"
  if [ -e "$folder" ]; then
    echo "$folder exists already. Give another folder." >&2
    exit 1
  fi
  start_postgres
  part="$folder.part"
  mkdir -p "$part"
  chmod 700 "$part"
  for name in studio mlflow; do
    database pg_dump -U mlflow -Fc "$name" > "$part/$name.dump"
  done
  files -czf - -C /data/uploads . > "$part/uploads.tar.gz"
  # The folder gets its name only when every file is complete.
  mv "$part" "$folder"
  echo "Saved in $folder. Also keep secrets/ and gateway/keys/ in a safe place."
}

restore() {
  folder="$1"
  for name in studio.dump mlflow.dump uploads.tar.gz; do
    if [ ! -s "$folder/$name" ]; then
      echo "$folder/$name is missing or empty. Nothing was changed." >&2
      exit 1
    fi
  done
  if [ "${CONFIRM:-}" != "yes" ]; then
    printf 'This replaces the agents, gates, users and files of this stack with %s.\nType "restore" to go on: ' "$folder"
    read -r answer
    [ "$answer" = "restore" ] || { echo "Nothing was changed."; exit 1; }
  fi
  # Nothing may write while the data changes.
  COMPOSE_PROFILES=mlflow docker compose stop studio-core studio-worker studio-beat mlflow
  start_postgres
  for name in studio mlflow; do
    database pg_restore -U mlflow --clean --if-exists --single-transaction --exit-on-error -d "$name" < "$folder/$name.dump"
  done
  files -xzf - -C /data/uploads < "$folder/uploads.tar.gz"
  echo "Restored from $folder. Start the stack: make up"
}

case "${1:-}" in
  save) save "${2:-backups/$(date +%Y-%m-%d-%H%M%S)}" ;;
  restore)
    [ -n "${2:-}" ] || { echo "Usage: scripts/backup.sh restore <folder>" >&2; exit 2; }
    restore "$2"
    ;;
  *) echo "Usage: scripts/backup.sh save [folder] | restore <folder>" >&2; exit 2 ;;
esac
