#!/bin/sh
# Waits until a URL answers with HTTP 2xx. Usage: wait_for.sh URL [SECONDS]
set -eu
url="$1"
limit="${2:-300}"
waited=0
until curl -fsS -o /dev/null "$url"; do
  if [ "$waited" -ge "$limit" ]; then
    echo "$url did not answer in $limit s" >&2
    exit 1
  fi
  sleep 5
  waited=$((waited + 5))
done
echo "$url answers (after $waited s)"
