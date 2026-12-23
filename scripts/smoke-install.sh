#!/usr/bin/env bash
# 설치 스모크: 한 커밋(병합 커밋·릴리스 태그)의 플러그인을 임시 HOME에 설치해 harness-init 생성물과 짧은 러너 실행이 되는지 본다.
# 이 저장소 merge_policy.smoke_cmd(병합 뒤 검증)와 release-verify.sh(릴리스 확인)가 쓴다.
#   smoke-install.sh [--ref <commit-ish>] [--repo <dir>] [--fetch-missing]   (기본: HEAD, 현재 위치의 git 최상위)
# - --fetch-missing: ref 객체가 저장소에 없으면(러너 post_merge_verify의 작업 트리에는 호스트가 만든 병합 커밋이 아직 없다)
#   격리 전에 origin에서 그 커밋만, 안 되면 HM_BASE_BRANCH를 받아 온다. 받는 것은 이 한 번뿐이고 스모크 본체는 네트워크를 쓰지 않는다.
# - 사용자 HOME·~/.ai-harness·설치된 플러그인을 건드리지 않는다: HOME·HM_DATA_DIR·XDG_CONFIG_HOME·CLAUDE_CONFIG_DIR·CODEX_HOME과
#   git 설정(GIT_CONFIG_GLOBAL·NOSYSTEM)을 mktemp 임시 루트 아래로 돌리고, 끝나면(실패·중단 포함) 지운다.
# - 네트워크·로그인을 쓰지 않는다: PATH 맨 앞에 실패하는 gh·curl 가드를 두고 fetch·push를 하지 않는다. 러너의 LLM은
#   아카이브 안의 가짜 런타임(tests/fixtures/driver)이다 — 회귀 테스트와 같은 단일 출처.
# - 생성은 LLM 없이 배치한 플러그인의 결정적 경로(harness-sync-state.sh plan·record, place-managed-file.sh)로 한다.
# - 실패하면 단계 이름과 로그 끝을 stderr에 내고 1로 끝난다.
set -euo pipefail

usage() {
  printf 'usage: %s [--ref <commit-ish>] [--repo <dir>] [--fetch-missing]\n' "${0##*/}" >&2
  exit 2
}

ref="HEAD" repo="" fetch_missing=0
while (($#)); do
  case "$1" in
    --ref) (($# >= 2)) && [[ -n "$2" ]] || usage; ref="$2"; shift 2 ;;
    --repo) (($# >= 2)) && [[ -n "$2" ]] || usage; repo="$2"; shift 2 ;;
    --fetch-missing) fetch_missing=1; shift ;;
    *) usage ;;
  esac
done
[[ -n "$repo" ]] || repo="$(git rev-parse --show-toplevel 2>/dev/null)" || { printf 'smoke: not inside a git repository; pass --repo\n' >&2; exit 2; }
repo="$(cd "$repo" && pwd -P)" || usage
if ((fetch_missing)) && ! git -C "$repo" rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then
  git -C "$repo" fetch -q --no-tags origin "$ref" 2>/dev/null \
    || { [[ -n "${HM_BASE_BRANCH:-}" ]] && git -C "$repo" fetch -q --no-tags origin "$HM_BASE_BRANCH"; } \
    || printf 'smoke: could not fetch %s from origin\n' "$ref" >&2
fi
sha="$(git -C "$repo" rev-parse --verify --quiet "$ref^{commit}")" || { printf 'smoke: unknown ref: %s\n' "$ref" >&2; exit 2; }

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/ai-harness-smoke.XXXXXX")"
TMP_ROOT="$(cd "$TMP_ROOT" && pwd -P)"
cleanup() { [[ -n "${TMP_ROOT:-}" && -d "$TMP_ROOT" ]] && rm -rf "$TMP_ROOT"; return 0; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
LOG="$TMP_ROOT/step.log"

STEP=""
step() { STEP="$1"; : >"$LOG"; }
ok() { printf 'smoke: %s ok\n' "$STEP"; }
die() { # 실패 사유 → 단계 이름과 로그 끝
  printf 'smoke: %s FAILED: %s\n' "$STEP" "$1" >&2
  [[ ! -s "$LOG" ]] || { printf -- '--- log tail (%s) ---\n' "$STEP" >&2; tail -n 30 "$LOG" >&2; }
  exit 1
}

# 격리 환경. 이후 모든 명령(러너 포함)이 이 값을 물려받는다.
SANDBOX_HOME="$TMP_ROOT/home"
GUARD_BIN="$TMP_ROOT/guard-bin"
mkdir -p "$SANDBOX_HOME" "$GUARD_BIN" "$TMP_ROOT/tmp"
export HOME="$SANDBOX_HOME"
export HM_DATA_DIR="$SANDBOX_HOME/.ai-harness" HARNESS_METRICS_DIR="$SANDBOX_HOME/.ai-harness"
export XDG_CONFIG_HOME="$SANDBOX_HOME/.config" XDG_CACHE_HOME="$SANDBOX_HOME/.cache"
export CLAUDE_CONFIG_DIR="$SANDBOX_HOME/.claude" CODEX_HOME="$SANDBOX_HOME/.codex"
export TMPDIR="$TMP_ROOT/tmp"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$TMP_ROOT/gitconfig" GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME="ai-harness smoke" GIT_AUTHOR_EMAIL="smoke@example.com"
export GIT_COMMITTER_NAME="ai-harness smoke" GIT_COMMITTER_EMAIL="smoke@example.com"
export HM_SETUP_HINT=0 HM_IMPACT_HINT=0 HM_BACKFILL_INTERVAL_HOURS=0 AI_HARNESS_HEADLESS=1
unset HM_APPROVAL HM_APPROVAL_REPOS HM_RUNTIME HM_RUNTIME_REPOS HM_TARGET_CI HM_TARGET_CI_REPOS HM_FOLLOWUP_ISSUES HM_FOLLOWUP_ISSUES_REPOS HM_DELIVERY_LEVEL HM_DELIVERY_LEVEL_REPOS \
  HM_PLUGIN_ROOT HM_FEATURE_RUNS_DIR GIT_DIR GIT_WORK_TREE 2>/dev/null || true
: >"$GIT_CONFIG_GLOBAL"
for tool in gh curl; do
  printf '#!/bin/sh\necho "smoke: network tool blocked: %s $*" >&2\nexit 97\n' "$tool" >"$GUARD_BIN/$tool"
  chmod 755 "$GUARD_BIN/$tool"
done
export PATH="$GUARD_BIN:$PATH"

# 1. 플러그인 배치: 설치 캐시와 같은 위치(러너의 plugin_root가 찾는 곳)에 아카이브를 푼다.
step install
version="$(git -C "$repo" show "$sha:.claude-plugin/plugin.json" 2>>"$LOG" | jq -r '.version // empty' 2>>"$LOG")" || true
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]] || die "cannot read the plugin version at $ref"
PLUGIN="$CLAUDE_CONFIG_DIR/plugins/cache/ai-harness/ai-harness/$version"
mkdir -p "$PLUGIN"
git -C "$repo" archive --format=tar "$sha" 2>>"$LOG" | tar -x -C "$PLUGIN" 2>>"$LOG" || die "git archive $ref"
for f in .codex-plugin/plugin.json release.json; do
  [[ "$(jq -r '.version // empty' "$PLUGIN/$f" 2>>"$LOG")" == "$version" ]] || die "dual manifest version mismatch: $f is not $version"
done
for f in scripts/harness-sync-state.sh scripts/place-managed-file.sh templates/managed-files.json tests/fixtures/smoke/repo/README.md tests/fixtures/driver/codex; do
  [[ -e "$PLUGIN/$f" ]] || die "missing in the archive: $f"
done
export HM_PLUGIN_ROOT="$PLUGIN"
ok

# 2. 고정 픽스처 저장소.
step fixture
PROJECT="$TMP_ROOT/project"
cp -R "$PLUGIN/tests/fixtures/smoke/repo" "$PROJECT"
{ git -C "$PROJECT" init -q -b main && git -C "$PROJECT" add -A && git -C "$PROJECT" commit -q -m init; } >>"$LOG" 2>&1 \
  || die "git init of the fixture"
ok

# 3. harness-init 생성물: 카탈로그 plan의 add 항목을 배치하고 manifest에 해시를 기록한다.
step generate
plan="$(bash "$PLUGIN/scripts/harness-sync-state.sh" plan --root "$PROJECT" --catalog "$PLUGIN/templates/managed-files.json" 2>>"$LOG")" \
  || die "harness-sync-state plan"
paths=()
while IFS= read -r p; do [[ -z "$p" ]] || paths+=("$p"); done <<<"$(jq -r '.items[]? | select(.action == "add") | .path' <<<"$plan" 2>>"$LOG")"
(( ${#paths[@]} > 0 )) || die "the plan has no artifacts to add"
args=() files=()
for p in "${paths[@]}"; do args+=(--path "$p"); files+=(--file "$p"); done
bash "$PLUGIN/scripts/place-managed-file.sh" --root "$PROJECT" "${args[@]}" >>"$LOG" 2>&1 || die "place-managed-file"
bash "$PLUGIN/scripts/harness-sync-state.sh" record --root "$PROJECT" --version "$version" "${files[@]}" >>"$LOG" 2>&1 || die "harness-sync-state record"
RUNNER=".ai-harness/workflows/workflow-driver.sh"
for f in "$RUNNER" .ai-harness/workflows/review-graph.json .ai-harness/workflows/feature-delivery-graph.json; do
  [[ -s "$PROJECT/$f" ]] || die "missing generated file: $f"
done
[[ -x "$PROJECT/$RUNNER" ]] || die "the runner is not executable"
[[ "$(jq -r '.harness_version // empty' "$PROJECT/.ai-harness/harness.json")" == "$version" ]] || die "manifest harness_version is not $version"
jq -e --arg p "$RUNNER" '.managed_files[$p].content_sha256 | type == "string"' "$PROJECT/.ai-harness/harness.json" >/dev/null 2>&1 \
  || die "manifest has no hash for $RUNNER"
while IFS= read -r f; do
  [[ -z "$f" ]] || bash -n "$PROJECT/$f" >>"$LOG" 2>&1 || die "syntax error in $f"
done <<<"$(printf '%s\n' "${paths[@]}" | grep '\.sh$' || true)"
while IFS= read -r f; do
  [[ -z "$f" ]] || jq -e . "$PROJECT/$f" >/dev/null 2>>"$LOG" || die "invalid JSON in $f"
done <<<"$(printf '%s\n' "${paths[@]}" | grep '\.json$' || true)"
{ git -C "$PROJECT" add -A && git -C "$PROJECT" commit -q -m "harness init"; } >>"$LOG" 2>&1 || die "commit of the generated files"
printf 'smoke: generated %s artifacts\n' "${#paths[@]}"
ok

# 4. 생성된 러너로 짧은 review 런(가짜 런타임). 커밋 안 된 변경 하나를 검토해 끝까지 가야 한다.
step review
printf 'change\n' >"$PROJECT/src/change.txt"
rc=0
(cd "$PROJECT" && env HM_FEATURE_RUNS_DIR="$TMP_ROOT/runs" FAKE_LOG="$TMP_ROOT/fake.log" FAKE_SCENARIO=rv_clean FAKE_CHECK=true \
  FAKE_DRIVER="$PROJECT/$RUNNER" PATH="$GUARD_BIN:$PLUGIN/tests/fixtures/driver:$PATH" \
  bash "$PROJECT/$RUNNER" start --workflow review --runtime codex --request "review the uncommitted change" --repo "$PROJECT") \
  </dev/null >>"$LOG" 2>&1 || rc=$?
state="$(find "$TMP_ROOT/runs" -name state.json 2>/dev/null | head -n 1)"
status="$(jq -r '.status // empty' "$state" 2>/dev/null || true)"
[[ "$rc" == 0 && "$status" == "done" ]] || die "review run ended with exit $rc, status ${status:-none}"
ok

printf 'smoke: %s (%s) installs and runs\n' "$ref" "${sha:0:12}"
