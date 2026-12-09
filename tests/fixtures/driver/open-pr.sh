#!/usr/bin/env bash
# workflow-driver 테스트용 가짜 guard pr_tool(scripts/open-pr.sh 흉내). 러너 publish(#309)가 --list-open·--ready·--status로 부른다.
# 호출은 $FAKE_LOG에 "open-pr <인자>"로, 만든 PR URL은 $FAKE_LOG.pr-created에, 본문 파일 내용은 $FAKE_LOG.pr-body에,
# --base 값은 $FAKE_LOG.pr-base에 남긴다. 실제 도구처럼 --list-open은 {url, head}만 내고, 대상은 --status의 base로만 답한다(#957):
# FAKE_PR_TOOL_BASE가 있으면 그 값, 없으면 기록된 --base(없으면 main).
set -euo pipefail
printf 'open-pr %s\n' "$*" >>"$FAKE_LOG"
url="https://github.com/acme/app/pull/7"
branch="$(git rev-parse --abbrev-ref HEAD)"
case "${1:-}" in
  --list-open)
    [[ ! -f "$FAKE_LOG.pr-created" ]] || jq -cn --arg u "$(<"$FAKE_LOG.pr-created")" --arg h "$branch" '{url:$u, head:$h}'
    exit 0 ;;
  --status)
    base="${FAKE_PR_TOOL_BASE:-}"
    [[ -n "$base" || ! -f "$FAKE_LOG.pr-base" ]] || base="$(<"$FAKE_LOG.pr-base")"
    jq -cn --arg h "$branch" --arg b "${base:-main}" '{state:"open", head:$h, base:$b, draft:false}'
    exit 0 ;;
  --ready)
    while (($#)); do
      [[ "$1" != --body-file ]] || cp "$2" "$FAKE_LOG.pr-body"
      [[ "$1" != --base ]] || printf '%s' "$2" >"$FAKE_LOG.pr-base"
      shift
    done
    printf '%s\n' "$url" >"$FAKE_LOG.pr-created"
    printf '%s\n' "$url" ;;
  *) echo "unexpected call: $*" >&2; exit 2 ;;
esac
