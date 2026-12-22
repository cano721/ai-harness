#!/usr/bin/env bash
# 릴리스 판정 영역(release-auto·release-auto-model·release-auto-backtest)이 lib.sh 다음에 source하는 공용 준비: fixture 저장소 사본, 격리 환경의 ra 실행, 가짜 CI 응답.
# 영역 파일이 아니다(tests/run.sh가 lib-*.sh를 건너뛴다).
# shellcheck disable=SC2034  # 여기서 정한 값은 영역 파일이 쓴다

RA_FX="$ROOT/tests/fixtures/release-auto"
RA_T="$TEST_TMP/ra"
RA_OUT="" RA_RC=0
bash "$RA_FX/make-repo.sh" "$RA_T/base"
RA_SHA="$(git -C "$RA_T/base/acme" rev-parse develop)"
RA_SHORT="${RA_SHA:0:12}"

ra_new() { # 이름 — 새 저장소 사본과 빈 데이터 폴더. RA_REPO·RA_DATA·RA_STUB·RA_RUNS를 정한다
  local d="$RA_T/$1"
  cp -R "$RA_T/base" "$d"
  git -C "$d/acme" remote set-url origin "$d/origin.git"
  jq -c --arg r "$d/acme" '.repo = $r' "$RA_T/base/repos.jsonl" >"$d/repos.jsonl"
  RA_DIR="$d" RA_REPO="$d/acme" RA_DATA="$d/data" RA_STUB="$d/stub" RA_RUNS="$d/data/release-auto/runs.jsonl"
  mkdir -p "$RA_DATA" "$RA_STUB" "$d/home" "$d/tmp"
  RA_ENV=(HM_RELEASE_AUTO=1 HM_RELEASE_AUTO_REPOS=acme=judge)
}
ra() { # 하위 명령... → RA_RC, RA_OUT(stdout+stderr). 모델 호출 간격은 RA_ENV로 주지 않으면 0(제한 없음)
  RA_RC=0
  RA_OUT="$(env HOME="$RA_DIR/home" TMPDIR="$RA_DIR/tmp" PATH="$RA_FX/bin:$PATH" HARNESS_METRICS_DIR="$RA_DATA" RA_STUB_DIR="$RA_STUB" \
    HM_RELEASE_AUTO_REPOS_CMD="cat $RA_DIR/repos.jsonl" HM_RELEASE_AUTO_INTERVAL_HOURS=0 ${RA_ENV[@]+"${RA_ENV[@]}"} bash "$ROOT/scripts/release-auto.sh" "$@" 2>&1)" || RA_RC=$?
}
lines() { if [[ -f "$1" ]]; then grep -c '' "$1" || true; else echo 0; fi; }
last() { tail -n 1 "$RA_RUNS" | jq -r "$1"; } # jq 식 → 마지막 판정의 값
models() { lines "$RA_STUB/claude.log"; }
ghs() { lines "$RA_STUB/gh.log"; }
push_change() { # 파일 내용 메시지 [조각 이름 소제목]
  echo "$2" >>"$RA_REPO/$1"
  if [[ -n "${4:-}" ]]; then mkdir -p "$RA_REPO/changelog.d"; printf '### %s\n\n- **항목** (#%s)\n' "$5" "${4%%-*}" >"$RA_REPO/changelog.d/$4"; fi
  git -C "$RA_REPO" add -A
  git -C "$RA_REPO" commit -q -m "$3"
  git -C "$RA_REPO" push -q origin develop
}
ci() { printf '%s\n' "$1" >"$RA_STUB/ci.json"; }
CI_FAIL='[{"status":"completed","conclusion":"failure","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:10:00Z"}]'
CI_RUN='[{"status":"in_progress","conclusion":"","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:10:00Z"}]'
refs_of() { # 저장소 상태 지문: 전체 ref·HEAD·작업 트리
  git -C "$RA_REPO" for-each-ref; git -C "$RA_REPO" rev-parse HEAD; git -C "$RA_REPO" status --porcelain; git -C "$RA_DIR/origin.git" for-each-ref
}
