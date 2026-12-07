#!/usr/bin/env bash
# workflow-driver 테스트용 가짜 guard pr_tool(scripts/open-pr.sh 흉내). 러너 publish(#309)가 --list-open·--ready로 부른다.
# 호출은 $FAKE_LOG에 "open-pr <인자>"로, 만든 PR URL은 $FAKE_LOG.pr-created에, 본문 파일 내용은 $FAKE_LOG.pr-body에 남긴다.
set -euo pipefail
printf 'open-pr %s\n' "$*" >>"$FAKE_LOG"
url="https://github.com/acme/app/pull/7"
branch="$(git rev-parse --abbrev-ref HEAD)"
case "${1:-}" in
  --list-open)
    [[ ! -f "$FAKE_LOG.pr-created" ]] || jq -cn --arg u "$(<"$FAKE_LOG.pr-created")" --arg h "$branch" '{url:$u, head:$h}'
    exit 0 ;;
  --ready)
    while (($#)); do
      [[ "$1" != --body-file ]] || cp "$2" "$FAKE_LOG.pr-body"
      shift
    done
    printf '%s\n' "$url" >"$FAKE_LOG.pr-created"
    printf '%s\n' "$url" ;;
  *) echo "unexpected call: $*" >&2; exit 2 ;;
esac
