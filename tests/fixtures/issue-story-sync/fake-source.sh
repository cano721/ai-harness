#!/usr/bin/env bash
# 동작 검증용 가짜 issue-source.sh(#1228): 호출을 HM_STORY_SYNC_LOG에 남기고, body는 이미 동기화한 GitHub 이슈를 돌려준다.
# 쓰기 동작은 로그만 남긴다. 상태가 있는 가짜 트래커는 tests/issue-story-sync/fake_tracker.py다.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -z "${HM_STORY_SYNC_LOG:-}" ]] || printf '%s\n' "$*" >>"$HM_STORY_SYNC_LOG"
case "${1:-}" in
  config) printf '{"source":"github","repo":"acme/svc","from":"default"}\n' ;;
  body) cat "$DIR/unchanged/issue.json" ;;
  set_body | attach | set_record) printf '{"ok":true}\n' ;;
  *) echo "unexpected $*" >&2; exit 2 ;;
esac
