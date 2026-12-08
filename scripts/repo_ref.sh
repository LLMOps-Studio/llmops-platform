#!/bin/sh
# Prints the git branch to build for one repository.
# REPO_REFS holds "repository=branch" pairs, separated by commas, e.g.
#   REPO_REFS="schema-lab=17-remove-streamlit,llmops-common=10-remove-streamlit"
# A repository that is not in the list builds from GIT_REF.
set -eu
repo="$1"
for pair in $(echo "${REPO_REFS:-}" | tr ',' ' '); do
  if [ "${pair%%=*}" = "$repo" ]; then
    echo "${pair#*=}"
    exit 0
  fi
done
echo "${GIT_REF:-main}"
