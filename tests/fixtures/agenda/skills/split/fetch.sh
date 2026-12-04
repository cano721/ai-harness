#!/usr/bin/env bash
# 가짜 어댑터(#734): 업무/개인 구분(personal). 업무 할 일 w1(필드 없음), 개인 할 일 p1(true), 잘못된 값 x1("yes" → 버림),
# 개인 답할 것 r1(true), 일정 e1(true → event라 버림). act.sh delete로 지운 id는 빼고 낸다.
set -euo pipefail
state="$HM_DATA_DIR/fixture-split"; mkdir -p "$state"
deleted="$(cat "$state/deleted" 2>/dev/null || true)"
emit() { case $'\n'"$deleted"$'\n' in *$'\n'"$1"$'\n'*) ;; *) printf '%s\n' "$2" ;; esac; }
today="$(python3 -I -c 'import datetime; print(datetime.date.today())')"
emit w1 '{"id":"w1","kind":"todo","title":"예시 업무 정리"}'
emit p1 '{"id":"p1","kind":"todo","title":"예시 개인 장보기","personal":true}'
emit x1 '{"id":"x1","kind":"todo","title":"예시 잘못된 구분","personal":"yes"}'
emit r1 '{"id":"r1","kind":"reply","title":"예시 가족 연락 답장","personal":true}'
emit e1 "{\"id\":\"e1\",\"kind\":\"event\",\"title\":\"예시 개인 일정\",\"start\":\"$today\",\"personal\":true}"
