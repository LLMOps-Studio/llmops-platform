#!/bin/sh
# Prints "repository@commit" of each repository that the Python image
# installs, at the branch that REPO_REFS or GIT_REF selects. The image takes
# it as REPO_HEADS: a new commit on one of the branches rebuilds the layers
# of evenbeam-sdk and the labs; without it, the build cache keeps old code.
#
# "repo_heads.sh studio" prints the commit of STUDIO_REF in evenbeam
# (a branch or a tag), for STUDIO_HEAD.
set -eu
org="${GIT_ORG:-evenbeam}"
here="$(dirname "$0")"
if [ "${1:-}" = "studio" ]; then
  ref="${STUDIO_REF:-main}"
  commit="$(git ls-remote "https://github.com/$org/evenbeam.git" "refs/heads/$ref" "refs/tags/$ref" | head -n 1 | cut -f1)"
  if [ -z "$commit" ]; then
    echo "No branch or tag '$ref' in $org/evenbeam." >&2
    exit 1
  fi
  echo "$commit"
  exit 0
fi
heads=""
for repo in evenbeam-sdk evenbeam-rag evenbeam-prompts evenbeam-schema evenbeam-review evenbeam-memory; do
  ref="$(sh "$here/repo_ref.sh" "$repo")"
  commit="$(git ls-remote "https://github.com/$org/$repo.git" "refs/heads/$ref" | cut -f1)"
  if [ -z "$commit" ]; then
    echo "No branch '$ref' in $org/$repo." >&2
    exit 1
  fi
  heads="$heads$repo@$commit "
done
echo $heads | tr ' ' ','
