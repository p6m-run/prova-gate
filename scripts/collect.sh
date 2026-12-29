#!/usr/bin/env bash
# Gathers the Prova run records (prova-results-* artifacts) for one commit of a repository, for
# compare.sh to read.
#
#   collect.sh --repo <owner/name> --sha <sha> --out <dir> [--wait <seconds>] [--exclude-run <id>]
#              [--via-pull-request]
#
# --wait: the head's suite may still be running, so wait up to this long for every other workflow
#   run on the commit to finish (polling every 30s). When the bound passes, it says which runs are
#   still going and exits 1: a bound is an outcome, never a hang.
# --via-pull-request: the base is usually a squash-merge commit nothing ran on, so when the commit
#   has no records of its own, use the records of the pull request that merged it (its head).
# Each artifact lands in <out>/<run id>-<artifact>/, with a .workflow file naming the workflow
# file the run came from (compare.sh --changed reads it).
# Needs gh, authenticated (GH_TOKEN) with actions:read on the repository.
set -euo pipefail

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

repo="" sha="" out="" wait=0 exclude="" via_pr=false
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) repo="${2:-}"; shift 2 ;;
    --sha) sha="${2:-}"; shift 2 ;;
    --out) out="${2:-}"; shift 2 ;;
    --wait) wait="${2:-}"; shift 2 ;;
    --exclude-run) exclude="${2:-}"; shift 2 ;;
    --via-pull-request) via_pr=true; shift ;;
    -h|--help) usage ;;
    *) echo "collect.sh: unknown argument: $1" >&2; usage ;;
  esac
done
[ -n "$repo" ] && [ -n "$sha" ] && [ -n "$out" ] || usage
mkdir -p "$out"

# Every workflow run on the commit but this one, as "<id> <status> <workflow path> <name>".
runs_for() {
  gh api --paginate "repos/$repo/actions/runs?head_sha=$1&per_page=100" \
    --jq ".workflow_runs[] | select((.id|tostring) != \"$exclude\") | \"\(.id) \(.status) \(.path) \(.name)\""
}

if [ "$wait" -gt 0 ]; then
  deadline=$(( $(date +%s) + wait ))
  while :; do
    pending=$(runs_for "$sha" | awk '$2 != "completed"')
    [ -z "$pending" ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
      echo "collect.sh: after ${wait}s these runs on $sha are still going:"
      echo "$pending" | sed 's/^/  /'
      exit 1
    fi
    sleep 30
  done
fi

# Downloads every unexpired prova-results-* artifact of the commit's runs; prints how many.
download() {
  local commit="$1" n=0 id path artifact
  while read -r id _ path _; do
    while IFS= read -r artifact; do
      [ -n "$artifact" ] || continue
      gh run download "$id" --repo "$repo" --name "$artifact" --dir "$out/$id-$artifact" >/dev/null
      printf '%s\n' "$path" > "$out/$id-$artifact/.workflow"
      n=$((n + 1))
    done < <(gh api --paginate "repos/$repo/actions/runs/$id/artifacts?per_page=100" \
      --jq '.artifacts[] | select(.expired | not) | select(.name | startswith("prova-results-")) | .name')
  done < <(runs_for "$commit")
  echo "$n"
}

found=$(download "$sha")
if [ "$found" -eq 0 ] && [ "$via_pr" = true ]; then
  pr_head=$(gh api "repos/$repo/commits/$sha/pulls" --jq '[.[] | select(.merged_at != null)][0].head.sha // ""')
  if [ -n "$pr_head" ]; then
    echo "collect.sh: $sha has no records of its own; using its pull request's head, $pr_head"
    found=$(download "$pr_head")
  fi
fi
echo "collect.sh: $found record artifact(s) for $repo@$sha in $out"
