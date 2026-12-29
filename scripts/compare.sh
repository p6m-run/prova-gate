#!/usr/bin/env bash
# The CM-03 verdict's comparison (docs/design.md): reads the Prova run records for a pull
# request's head commit and for its base, and fails unless the head passes every proof the base
# passed, has no failed or flaky proof, and every record is for the commit it should be.
# A base with nothing passing is no baseline: the head must then be green, and the output says so.
#
#   compare.sh --head-sha <sha> --head <dir> --base <dir> [--retired <file>] [--changed <file>]
#
# <dir> holds run records (any last-run.json below it, one per job: how the workflow downloads
# the prova-results-* artifacts). The retired list names proofs the pull request takes out of
# the suite, one per line; '#' starts a comment. The changed list names the files the pull
# request changes; a head record whose directory (or a parent below <dir>) holds a .workflow file
# naming one of them is warned about. Exit 0 passes, 1 fails, 2 is a usage error.
set -euo pipefail

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

head_sha="" head_dir="" base_dir="" retired="" changed=""
while [ $# -gt 0 ]; do
  case "$1" in
    --head-sha) head_sha="${2:-}"; shift 2 ;;
    --head) head_dir="${2:-}"; shift 2 ;;
    --base) base_dir="${2:-}"; shift 2 ;;
    --retired) retired="${2:-}"; shift 2 ;;
    --changed) changed="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "compare.sh: unknown argument: $1" >&2; usage ;;
  esac
done
[ -n "$head_sha" ] && [ -d "$head_dir" ] && [ -d "$base_dir" ] || usage
command -v jq >/dev/null || { echo "compare.sh: jq is required" >&2; exit 2; }

records() { find "$1" -type f -name last-run.json | LC_ALL=C sort; }
# Read without mapfile, so the script runs on bash 3.2 (macOS) as on the runners.
head_records=() base_records=()
while IFS= read -r f; do head_records+=("$f"); done < <(records "$head_dir")
while IFS= read -r f; do base_records+=("$f"); done < <(records "$base_dir")

failed=0
fail() { echo "FAIL  $*"; failed=1; }

if [ "${#head_records[@]}" -eq 0 ]; then
  fail "no run record for $head_sha, the pull request's head."
  echo "      The repository's suite must upload its run record: prova-rs/run-action does it by"
  echo "      default (upload: auto) with prova 0.30.25 or newer. Check that the suite ran on this"
  echo "      commit and finished."
fi
[ "$failed" -eq 0 ] || exit 1

# A record proves only the commit it names.
for f in "${head_records[@]}"; do
  commit=$(jq -r '.commit // ""' "$f")
  if [ "$commit" != "$head_sha" ]; then
    fail "${f#"$head_dir"/} is a record of ${commit:-no commit}, not of $head_sha."
  fi
done
[ "$failed" -eq 0 ] || exit 1

# Each proof's best and worst status across the head records: red in any record wins.
status_of() { jq -r '.executed // {} | to_entries[] | "\(.value)\t\(.key)"' "$@"; }
head_passed=$(status_of "${head_records[@]}" | awk -F'\t' '$1=="passed"{print $2}' | LC_ALL=C sort -u)
base_passed=""
if [ "${#base_records[@]}" -gt 0 ]; then
  base_passed=$(status_of "${base_records[@]}" | awk -F'\t' '$1=="passed"{print $2}' | LC_ALL=C sort -u)
fi

# A changed workflow can write any record it likes: say so, so the code-owner reviewer looks.
if [ -n "$changed" ] && [ -f "$changed" ]; then
  for f in "${head_records[@]}"; do
    d=$(dirname "$f")
    while [ "$d" != "$head_dir" ] && [ "$d" != "/" ] && [ "$d" != "." ]; do
      if [ -f "$d/.workflow" ]; then
        wf=$(head -1 "$d/.workflow")
        if [ -n "$wf" ] && grep -qxF -- "$wf" "$changed"; then
          echo "WARN  ${f#"$head_dir"/} comes from $wf, which this pull request changes; its code-owner reviewer must check that the workflow still records what it runs."
          [ -n "${GITHUB_ACTIONS:-}" ] && echo "::warning file=$wf::The CM-03 verdict read a run record from this workflow, which the pull request changes."
        fi
        break
      fi
      d=$(dirname "$d")
    done
  done
fi

while IFS=$'\t' read -r status proof; do
  [ -n "$proof" ] || continue
  case "$status" in
    failed|flaky) fail "$status: $proof" ;;
  esac
done < <(status_of "${head_records[@]}" | LC_ALL=C sort -u)

# No baseline (no base record, or none passing): the head must be green, and we say so.
if [ -z "$base_passed" ]; then
  if [ -z "$head_passed" ]; then
    fail "no proof passed on the head, and the base has no baseline either."
  fi
  if [ "$failed" -eq 0 ]; then
    echo "ok    no baseline: the base has no run record with a passing proof, so nothing was compared."
    echo "ok    the head is green ($(grep -c . <<<"$head_passed") proofs passed, none failed or flaky); the comparison applies from the next pull request."
  fi
  exit "$failed"
fi

retired_list=""
if [ -n "$retired" ] && [ -f "$retired" ]; then
  retired_list=$(sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$retired" | LC_ALL=C sort -u)
fi

base_count=0 kept=0
while IFS= read -r proof; do
  [ -n "$proof" ] || continue
  base_count=$((base_count + 1))
  if grep -qxF -- "$proof" <<<"$head_passed"; then
    kept=$((kept + 1))
  elif [ -n "$retired_list" ] && grep -qxF -- "$proof" <<<"$retired_list"; then
    echo "retired: $proof"
  else
    fail "passed on the base, but didn't pass on the head: $proof"
  fi
done <<<"$base_passed"

if [ "$failed" -eq 0 ]; then
  echo "ok    $kept of $base_count base proofs still pass on $head_sha; ${#head_records[@]} head record(s), ${#base_records[@]} base record(s)."
  echo "ok    $base_count base proofs still pass (or are retired), and the head has no failed or flaky proof."
fi
exit "$failed"
