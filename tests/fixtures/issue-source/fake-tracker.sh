#!/usr/bin/env bash
# issue-source.sh command 어댑터 테스트용 가짜 트래커: <동작> <인자...> → JSON
printf '%s\n' "$*" >>"${FAKE_TRACKER_LOG:-/dev/null}"
[[ "${FAKE_TRACKER_MODE:-}" == bad ]] && { echo "not json"; exit 0; }
case "$1" in
  fetch) jq -cn --arg id "$2" '{id:$id,title:("T " + $id),labels:["x"],type:"bug",author:"carol",author_id:"u-7"}' ;;
  candidates) jq -cn '[{id:1,title:"one"},{id:"2",title:"two",url:"https://tracker.example.com/t/2",acceptance:["a"]}]' ;;
  comments) jq -cn '[{id:"c1",author:"dave",author_id:"u-9",body:"hi",created:"2026-11-02T00:00:00Z"}]' ;;
  set_state|comment|link_pr) echo '{"ok":true}'; exit "${FAKE_TRACKER_RC:-0}" ;;
  *) exit 9 ;;
esac
