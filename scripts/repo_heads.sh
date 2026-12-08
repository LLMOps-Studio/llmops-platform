#!/bin/sh
# Prints "repository@commit" of each repository that the Python image
# installs, at the branch that REPO_REFS or GIT_REF selects. The image takes
# it as REPO_HEADS: a new commit on one of the branches rebuilds the layers
# of llmops-common and the labs; without it, the build cache keeps old code.
set -eu
org="${GIT_ORG:-LLMOps-Studio}"
here="$(dirname "$0")"
heads=""
for repo in llmops-common rag-benchmark-lab promptops-lab schema-lab review-lab memory-lab; do
  ref="$(sh "$here/repo_ref.sh" "$repo")"
  commit="$(git ls-remote "https://github.com/$org/$repo.git" "refs/heads/$ref" | cut -f1)"
  if [ -z "$commit" ]; then
    echo "No branch '$ref' in $org/$repo." >&2
    exit 1
  fi
  heads="$heads$repo@$commit "
done
echo $heads | tr ' ' ','
