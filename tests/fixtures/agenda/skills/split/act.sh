#!/usr/bin/env bash
# 가짜 delete(#734): 호출 인자를 기록하고, 지운 id는 다음 fetch가 내지 않게 한다.
set -euo pipefail
state="$HM_DATA_DIR/fixture-split"; mkdir -p "$state"
printf '%s\n' "$*" >>"$state/calls"
case "$1" in
  delete) printf '%s\n' "$2" >>"$state/deleted" ;;
esac
