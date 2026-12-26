#!/usr/bin/env sh
# Copy the data of the stack to a folder, or put a copy back.
#
# Usage: scripts/backup.sh save [folder]     default: backups/<date>
#        scripts/backup.sh restore <folder>
#
# A copy has the two databases (studio, mlflow) and the uploaded files.
# secrets/ and gateway/keys/ are not in it: keep them in a safe place, a
# restore on another computer needs them. The key that opens the names, logs
# and comments goes to secrets/data-keys/, never into the copy: who gets only
# the copy cannot read them.
set -eu

# Reads the files in the container that holds the volume.
files() { docker compose run --rm --no-deps -T --entrypoint tar studio-core "$@"; }
# Writes the files back. The folder belongs to the user of the services, so
# tar needs FOWNER to set its time; only this container gets it.
put_files() { docker compose run --rm --no-deps -T --cap-add FOWNER --entrypoint tar studio-core "$@"; }
# Writes the key as the user of the services: a key of root is closed to them.
put_key() { docker compose run --rm --no-deps -T --user evenbeam --entrypoint tar studio-core "$@"; }
database() { docker compose exec -T postgres "$@"; }

# The key file of studio-core, relative to the uploads.
KEY=.secrets/studio.key
KEYS=secrets/data-keys

save_key() {
  files -cf - -C /data/uploads .secrets 2>/dev/null | tar -xOf - "$KEY" > "$1/key" 2>/dev/null || true
  if [ ! -s "$1/key" ]; then
    rm -f "$1/key"
    return 0
  fi
  name=$(sha256sum "$1/key" | cut -c1-12)
  (umask 077 && mkdir -p "$KEYS" && cat "$1/key" > "$KEYS/$name.key")
  rm -f "$1/key"
  echo "$name" > "$1/key.name"
}

restore_key() {
  [ -s "$1/key.name" ] || return 0
  key="$KEYS/$(cat "$1/key.name").key"
  work=$(mktemp -d)
  mkdir -p "$work/.secrets"
  (umask 077 && cat "$key" > "$work/$KEY")
  tar -cf - -C "$work" .secrets | put_key -xf - -C /data/uploads
  rm -rf "$work"
}

start_postgres() {
  docker compose up -d postgres
  tries=0
  # Over TCP: a new volume answers only on the socket until it has its databases.
  until database pg_isready -q -h 127.0.0.1 -U mlflow; do
    tries=$((tries + 1))
    [ "$tries" -lt 60 ] || { echo "Postgres does not answer." >&2; exit 1; }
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
  files -czf - -C /data/uploads --exclude=./.secrets . > "$part/uploads.tar.gz"
  save_key "$part"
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
  if [ -s "$folder/key.name" ] && [ ! -s "$KEYS/$(cat "$folder/key.name").key" ]; then
    echo "$KEYS/$(cat "$folder/key.name").key is missing. Without it the names, logs and comments of this copy cannot be read. Nothing was changed." >&2
    exit 1
  fi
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
  put_files -xzf - -C /data/uploads < "$folder/uploads.tar.gz"
  restore_key "$folder"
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
