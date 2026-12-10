#!/usr/bin/env bash
# 회귀 테스트 — 프레임워크 함정 규칙(#886, #858 하위 2): harness-sync-state.sh plan이 감지된 함정을 보호 파일
# (code-conventions.md·reviewer 페르소나)에 넣을 framework_trap 제안으로 내고, 파일은 쓰지 않으며 사람 문구는 다시 제안하지 않는다.
# harness-init SKILL이 처음 생성할 때 같은 정의 문구로 '트랜잭션' 절·Critical 항목을 쓰도록 안내하는지도 본다.
# 다루는 파일: scripts/harness-sync-state.sh scripts/framework-traps.sh scripts/framework-traps skills/harness-init/SKILL.md
# 실행: bash tests/run.sh init-sync-traps
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SYNC="$ROOT/scripts/harness-sync-state.sh"
CATALOG="$ROOT/templates/managed-files.json"
TRAP_DEF="$ROOT/scripts/framework-traps/chained-transaction-manager.json"
JAVA_REL=src/main/java/com/example/TxConfig.java
CONV_REL=.ai-harness/docs/code-conventions.md

# 공통 fixture: manifest·트랜잭션 절 없는 code-conventions.md·함정 문구 없는 reviewer.md.
DEFAULT_MANIFEST='{"level":"standard","integrations":["claude"]}'
trap_project() { # name [manifest-json]
  local dir="$TEST_TMP/$1" manifest="${2:-$DEFAULT_MANIFEST}"
  mkdir -p "$dir/.ai-harness/docs" "$dir/.claude/agents"
  printf '%s\n' "$manifest" >"$dir/.ai-harness/harness.json"
  printf '# Code Conventions\n\n## 셸\n\n- 규칙 하나\n' >"$dir/$CONV_REL"
  printf -- '---\nname: reviewer\n---\n\n## Critical\n\n- 보안 취약점\n' >"$dir/.claude/agents/reviewer.md"
  printf '%s' "$dir"
}
add_chained() { # dir
  mkdir -p "$1/$(dirname "$JAVA_REL")"
  cat >"$1/$JAVA_REL" <<'EOF'
package com.example;

@Configuration
public class TxConfig {
    @Primary
    @Bean
    public PlatformTransactionManager transactionManager(JpaTransactionManager a, DataSourceTransactionManager b) {
        return new ChainedTransactionManager(a, b);
    }
}
EOF
}
plan_traps() { # dir -> framework_trap 제안 배열
  local out
  out="$("$SYNC" plan --root "$1" --catalog "$CATALOG")" || fail "plan exit $? for $1"
  jq -c '[.suggestions[] | select(.type == "framework_trap")]' <<<"$out"
}
targets() { jq -r '[.[].target] | sort | join(",")' <<<"$1"; }

# 감지된 함정은 conventions·reviewer 대상마다 제안 한 건이 되고, 정의 문구·감지 파일·보호 파일 안내를 싣는다. (AC-1)
P="$(trap_project detect)"
add_chained "$P"
TRAPS_OUT="$(plan_traps "$P")"
assert_eq 2 "$(jq length <<<"$TRAPS_OUT")" "framework_trap count on detection"
assert_eq "$CONV_REL,.claude/agents/reviewer.md" "$(targets "$TRAPS_OUT")" "framework_trap targets"
assert_eq true "$(jq --arg f "$JAVA_REL" 'all(.trap == "chained-transaction-manager" and (.files | index($f)) != null and .section == "트랜잭션")' <<<"$TRAPS_OUT")" "framework_trap trap/files/section"
CONV_TEXT="$(jq -r --arg t "$CONV_REL" '.[] | select(.target == $t) | .text' <<<"$TRAPS_OUT")"
assert_eq "$(jq -r .convention "$TRAP_DEF")" "$CONV_TEXT" "conventions suggestion uses definition convention"
assert_contains "$CONV_TEXT" "JPA 외 저장소" "conventions suggestion scope note"
assert_eq "$(jq -r .review_check "$TRAP_DEF")" "$(jq -r '.[] | select(.target == ".claude/agents/reviewer.md") | .text' <<<"$TRAPS_OUT")" "reviewer suggestion uses review_check"
assert_contains "$(jq -r '.[0].detail' <<<"$TRAPS_OUT")" "protected file" "framework_trap detail"
pass "plan suggests framework_trap for conventions and reviewer when a trap is detected"

# plan은 보호 파일을 쓰지 않는다. (AC-4)
sha_all() { # dir
  local f
  for f in "$CONV_REL" .claude/agents/reviewer.md .ai-harness/harness.json; do
    if command -v shasum >/dev/null; then shasum -a 256 "$1/$f"; else sha256sum "$1/$f"; fi
  done
}
BEFORE="$(sha_all "$P")"
"$SYNC" plan --root "$P" --catalog "$CATALOG" >/dev/null || fail "plan exit"
assert_eq "$BEFORE" "$(sha_all "$P")" "protected files unchanged by plan"
pass "plan leaves protected files untouched"

# 함정이 없으면 framework_trap이 없고, 다른 suggestions 동작은 그대로다. (AC-2)
P="$(trap_project none)"
mkdir -p "$P/$(dirname "$JAVA_REL")"
cat >"$P/$JAVA_REL" <<'EOF'
package com.example;

@Configuration
public class TxConfig {
    @Primary
    @Bean
    public PlatformTransactionManager transactionManager(EntityManagerFactory emf) {
        return new JpaTransactionManager(emf);
    }
}
EOF
assert_eq 0 "$(plan_traps "$P" | jq length)" "no framework_trap with JpaTransactionManager"
P="$(trap_project empty)"
assert_eq 0 "$(plan_traps "$P" | jq length)" "no framework_trap without sources"
pass "plan emits no framework_trap when no trap is detected"

# 사람이 쓰거나 고친 문구가 있는 대상에는 다시 제안하지 않는다. (AC-3)
P="$(trap_project kept-both)"
add_chained "$P"
printf '\n### 트랜잭션\n\n- 팀이 고친 문구: 체인 매니저는 기본으로 두지 않는다.\n' >>"$P/$CONV_REL"
printf -- '- ChainedTransactionManager 기본 등록 금지(팀 문구)\n' >>"$P/.claude/agents/reviewer.md"
assert_eq 0 "$(plan_traps "$P" | jq length)" "no framework_trap when both targets already carry human text"
P="$(trap_project kept-conv)"
add_chained "$P"
printf '\n## 트랜잭션\n\n- 사람 문구\n' >>"$P/$CONV_REL"
assert_eq ".claude/agents/reviewer.md" "$(targets "$(plan_traps "$P")")" "only reviewer suggested when conventions has the section"
P="$(trap_project kept-reviewer)"
add_chained "$P"
printf -- '- ChainedTransactionManager 확인\n' >>"$P/.claude/agents/reviewer.md"
assert_eq "$CONV_REL" "$(targets "$(plan_traps "$P")")" "only conventions suggested when reviewer mentions the type"
pass "plan preserves human-edited trap text"

# reviewer 대상은 integrations와 roles.reviewer로 해석하고, 있는 파일만 대상이다. (AC-5)
P="$(trap_project codex '{"level":"standard","integrations":["claude","codex"]}')"
add_chained "$P"
mkdir -p "$P/.codex/agents"
printf 'name = "reviewer"\n' >"$P/.codex/agents/reviewer.toml"
assert_eq "$CONV_REL,.claude/agents/reviewer.md,.codex/agents/reviewer.toml" "$(targets "$(plan_traps "$P")")" "codex reviewer target"
P="$(trap_project stack '{"level":"standard","integrations":["claude"],"roles":{"reviewer":{"source":"stack","agents":["fe-architect"]}}}')"
add_chained "$P"
printf -- '---\nname: fe-architect\n---\n' >"$P/.claude/agents/fe-architect.md"
assert_eq "$CONV_REL,.claude/agents/fe-architect.md" "$(targets "$(plan_traps "$P")")" "stack reviewer target"
pass "plan resolves reviewer persona targets from integrations and roles"

# 정의 폴더가 비면 감지가 없고 plan은 성공한다. (AC-6)
P="$(trap_project empty-defs)"
add_chained "$P"
mkdir -p "$TEST_TMP/no-defs"
OUT="$(HM_FRAMEWORK_TRAPS_DIR="$TEST_TMP/no-defs" "$SYNC" plan --root "$P" --catalog "$CATALOG")" || fail "plan exit with empty defs dir"
assert_eq 0 "$(jq '[.suggestions[] | select(.type == "framework_trap")] | length' <<<"$OUT")" "no framework_trap with empty defs dir"
pass "plan tolerates an empty trap definition folder"

# 정의 문구 단일 출처는 JPA 외 저장소 해당 없음을 적는다. (AC-8)
assert_contains "$(jq -r .convention "$TRAP_DEF")" "JPA 외 저장소" "definition convention scope note"
pass "trap definition states it does not apply outside JPA"

# harness-init은 처음 생성할 때 스캐너 결과로 '트랜잭션' 절과 Critical 항목을 쓰고, sync는 framework_trap 제안을 표로 넘긴다. (AC-7)
# shellcheck disable=SC2016  # 백틱을 문자 그대로 찾는다
for phrase in 'framework-traps.sh --root .' '### 트랜잭션' 'JPA 외 저장소' 'Critical' '절도 항목도 쓰지 않는다' '`framework_trap`'; do
  assert_contains "$HARNESS_INIT_CONTENT" "$phrase" "harness-init framework trap rule: $phrase"
done
pass "harness-init documents framework trap conventions and sync suggestions"

# 인정된 함정(#1008)은 제안하지 않고 acknowledged_traps에 사유와 함께 싣는다. manifest는 바꾸지 않는다.
plan_out() { # dir
  "$SYNC" plan --root "$1" --catalog "$CATALOG" || fail "plan exit $? for $1"
}
ACK_MANIFEST='{"level":"standard","integrations":["claude"],"framework_traps":{"acknowledged":[{"id":"chained-transaction-manager","reason":"multi datasource by design"}]}}'
P="$(trap_project ack "$ACK_MANIFEST")"
add_chained "$P"
MANIFEST_BEFORE="$(cat "$P/.ai-harness/harness.json")"
OUT="$(plan_out "$P")"
assert_eq 0 "$(jq '[.suggestions[] | select(.type == "framework_trap")] | length' <<<"$OUT")" "acknowledged trap is not suggested"
assert_eq 1 "$(jq '.acknowledged_traps | length' <<<"$OUT")" "one acknowledged_traps entry"
assert_eq "chained-transaction-manager|multi datasource by design|[\"$JAVA_REL\"]|$(jq -r .title "$TRAP_DEF")" \
  "$(jq -r '.acknowledged_traps[0] | "\(.trap)|\(.reason)|\(.files | tojson)|\(.title)"' <<<"$OUT")" "acknowledged_traps entry fields"
assert_eq "$MANIFEST_BEFORE" "$(cat "$P/.ai-harness/harness.json")" "plan leaves manifest unchanged with acknowledged traps"
pass "plan reports acknowledged traps instead of suggesting them"

P="$(trap_project ack-none)"
add_chained "$P"
OUT="$(plan_out "$P")"
assert_eq "2|[]" "$(jq -r '"\([.suggestions[] | select(.type == "framework_trap")] | length)|\(.acknowledged_traps | tojson)"' <<<"$OUT")" "unacknowledged trap keeps suggestions and empty acknowledged_traps"
P="$(trap_project ack-undetected "$ACK_MANIFEST")"
assert_eq "[]" "$(plan_out "$P" | jq -c .acknowledged_traps)" "undetected acknowledged trap is not reported"
P="$(trap_project ack-blank '{"level":"standard","integrations":["claude"],"framework_traps":{"acknowledged":[{"id":"chained-transaction-manager","reason":" "}]}}')"
add_chained "$P"
OUT="$(plan_out "$P")"
assert_eq "2|[]" "$(jq -r '"\([.suggestions[] | select(.type == "framework_trap")] | length)|\(.acknowledged_traps | tojson)"' <<<"$OUT")" "blank reason is not an acknowledgement"
P="$(trap_project ack-bad-shape '{"level":"standard","integrations":["claude"],"framework_traps":["chained-transaction-manager"]}')"
add_chained "$P"
assert_eq 2 "$(plan_out "$P" | jq '[.suggestions[] | select(.type == "framework_trap")] | length')" "malformed framework_traps keeps suggestions"
pass "plan only honours well-formed acknowledgements of detected traps"

# shellcheck disable=SC2016  # 백틱을 문자 그대로 찾는다
for phrase in '`acknowledged_traps`' '인정됨(<사유>)' 'framework_traps.acknowledged'; do
  assert_contains "$HARNESS_INIT_CONTENT" "$phrase" "harness-init acknowledged trap rule: $phrase"
done
pass "harness-init documents acknowledged framework traps"

finish_tests
