#!/usr/bin/env bash
# Run all end-to-end groups, or only the named groups:
#   bash tests/run.sh                 # every group, in parallel
#   bash tests/run.sh picker          # one group
#   bash tests/run.sh state-list picker
#   bash tests/run.sh --serial        # every group, sequentially
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TEST_GROUPS=(state-list picker detection hooks installer)

usage() {
  printf 'Usage: bash tests/run.sh [--serial] [group ...]\n'
  printf 'Groups: %s\n' "${TEST_GROUPS[*]}"
}

serial=0
while (( $# > 0 )); do
  case $1 in
    --serial) serial=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) break ;;
  esac
done

selected=("$@")
(( ${#selected[@]} > 0 )) || selected=("${TEST_GROUPS[@]}")

for group in "${selected[@]}"; do
  case $group in
    state-list|picker|detection|hooks|installer) ;;
    *)
      printf 'unknown test group: %s\n' "$group" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if (( serial || ${#selected[@]} == 1 )); then
  for group in "${selected[@]}"; do
    printf '==> %s\n' "$group"
    bash "$ROOT/tests/$group.sh" || exit $?
  done
  exit 0
fi

RUN_TMP=$(mktemp -d)
trap 'rm -rf "$RUN_TMP"' EXIT
pids=()

printf 'running %d test groups in parallel\n' "${#selected[@]}"
for group in "${selected[@]}"; do
  ( bash "$ROOT/tests/$group.sh" >"$RUN_TMP/$group.log" 2>&1 ) &
  pids+=("$!")
done

overall=0
for i in "${!selected[@]}"; do
  group=${selected[$i]}
  if wait "${pids[$i]}"; then
    group_status=0
  else
    group_status=$?
  fi
  printf '==> %s\n' "$group"
  cat "$RUN_TMP/$group.log"
  if (( group_status != 0 && overall == 0 )); then
    overall=$group_status
  fi
done

exit "$overall"