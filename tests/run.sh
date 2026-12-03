#!/usr/bin/env bash
# Run all end-to-end groups, or only the named groups:
#   bash tests/run.sh                 # every group
#   bash tests/run.sh picker          # one group
#   bash tests/run.sh state-list picker
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TEST_GROUPS=(state-list picker detection hooks installer)

usage() {
  printf 'Usage: bash tests/run.sh [group ...]\n'
  printf 'Groups: %s\n' "${TEST_GROUPS[*]}"
}

if [[ ${1:-} == '-h' || ${1:-} == '--help' ]]; then
  usage
  exit 0
fi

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
  printf '==> %s\n' "$group"
  bash "$ROOT/tests/$group.sh" || exit $?
done