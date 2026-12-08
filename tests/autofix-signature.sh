#!/usr/bin/env bash
# 회귀 테스트 — Datadog 시그니처 원인 분리(#728): 래퍼 프레임·Caused by가 다른 에러를 한 시그니처로 합치지 않고,
# 옛 규칙(v1) 시그니처의 상태·재발 검증이 새 규칙(v2)으로 갈라진 묶음에도 이어진다.
# 다루는 파일: scripts/monitor-fetch.sh(DD_GROUP·datadog_list·datadog_key_for_hash), scripts/autofix-auto.sh(verify·candidates·sweep·status)
# 실행: bash tests/run.sh autofix-signature
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-autofix.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-autofix.sh"

# Datadog 로그 fixture: dd_rows <kind> <stack> <message> <건수>는 행 배열을 낸다. @N@은 행 번호로 바뀐다.
dd_rows() {
  jq -n --arg k "$1" --arg st "$2" --arg m "$3" --argjson n "$4" '[range($n) as $i | {attributes:{service:"api",
    timestamp:"2026-10-28T0\($i % 10):00:00Z",
    attributes:{error:{kind:$k,message:($m | gsub("@N@"; "\($i)")),stack:($st | gsub("@N@"; "\($i)"))}}}}]'
}
dd_write() { jq -s '{data:add}' >"$AF_STUB/dd-logs.json"; }
dd_sigs() { af_fetch list --root "$AF_REPO"; }
dd_titles() { dd_sigs | jq -r '.title' | sort; }

AF_KAFKA_WRAP=$'org.springframework.kafka.listener.ListenerExecutionFailedException: Listener method could not be invoked\n\tat org.springframework.kafka.listener.KafkaMessageListenerContainer$ListenerConsumer.decorateException(KafkaMessageListenerContainer.java:2923)\n\tat org.springframework.kafka.listener.KafkaMessageListenerContainer$ListenerConsumer.doInvokeOnMessage(KafkaMessageListenerContainer.java:2870)\n'
AF_CAUSE_NOTFOUND=$'Caused by: com.acme.DataNotFoundException: order @N@ not found\n\tat com.acme.OrderService.find(OrderService.java:4@N@)\n\tat com.acme.OrderListener.on(OrderListener.java:21)\n'
AF_CAUSE_NPE=$'Caused by: java.lang.NullPointerException: Cannot invoke "String.length()" because "s" is null\n\tat com.acme.OrderService.pay(OrderService.java:7@N@)\n\tat com.acme.OrderListener.on(OrderListener.java:21)\n'
AF_KAFKA_FIX="$({ dd_rows ListenerExecutionFailedException "$AF_KAFKA_WRAP$AF_CAUSE_NOTFOUND" "order @N@ failed" 4
  dd_rows ListenerExecutionFailedException "$AF_KAFKA_WRAP$AF_CAUSE_NPE" "order @N@ failed" 4; } | jq -sc 'add')"

af_manifest '{"provider":"datadog","query":"service:api status:error","min_events":3,"deploy_branch":"main","grace_hours":0,"quiet_hours":0}'

# 원인 체인 없는 기존 로그(tests/autofix.sh의 줄 번호만 다른 묶음)는 시그니처 문자열도 제목도 그대로다 — 추적 중인 시그니처가 바뀌지 않게.
dd_rows IllegalStateException $'java.lang.IllegalStateException\n\tat com.acme.Order.pay(Order.java:4@N@)\n\tat com.acme.Api.call(Api.java:9)' "order @N@ missing" 12 | dd_write
AF_PLAIN="$(dd_sigs)"
assert_eq "1" "$(printf '%s\n' "$AF_PLAIN" | grep -c .)" "a stack without a cause chain stays one group"
assert_eq "datadog:013e27fae9e43ee6" "$(jq -r '.signature' <<<"$AF_PLAIN")" "a stack without a cause chain keeps its v1 signature"
assert_eq "IllegalStateException: order 0 missing" "$(jq -r '.title' <<<"$AF_PLAIN")" "a stack without a cause chain keeps its title"
pass "datadog signature without a cause chain is unchanged"

# Spring Kafka 래퍼가 첫 프레임이어도 마지막 Caused by가 다르면 다른 시그니처이고, 제목이 근본 원인을 보여 준다.
printf '%s\n' "$AF_KAFKA_FIX" | dd_write
AF_KAFKA_LIST="$(dd_sigs)"
assert_eq "2" "$(printf '%s\n' "$AF_KAFKA_LIST" | grep -c .)" "different root causes behind the same kafka wrapper are two signatures"
assert_contains "$(dd_titles)" " → NullPointerException: Cannot invoke" "the title names the NullPointerException cause"
assert_contains "$(dd_titles)" " → DataNotFoundException: order 0 not found" "the title names the DataNotFoundException cause"
pass "datadog splits signatures by the last Caused by behind a wrapper frame"

# 같은 근본 원인에서 줄 번호·숫자 ID·uuid만 다르면 한 시그니처로 남는다.
dd_rows ListenerExecutionFailedException "$AF_KAFKA_WRAP"$'Caused by: com.acme.DataNotFoundException: order @N@ not found\n\tat com.acme.Job_123e4567-e89b-12d3-a456-42661417400@N@.run(Job.java:4@N@)\n\tat com.acme.Handler$Lambda$1@N@/0x00007f12ab@N@.run(Handler.java:2@N@)\n' "order @N@ failed" 4 | dd_write
assert_eq "1" "$(dd_sigs | grep -c .)" "line numbers, numeric ids and uuids do not split the same root cause"
pass "datadog keeps one signature for the same root cause"

# 원인 체인이 없어도 첫 Java 프레임이 리플렉션 래퍼면 그 다음 비래퍼 프레임으로 가른다.
AF_REFLECT=$'java.lang.IllegalStateException: boom\n\tat jdk.internal.reflect.NativeMethodAccessorImpl.invoke0(Native Method)\n\tat jdk.internal.reflect.DelegatingMethodAccessorImpl.invoke(DelegatingMethodAccessorImpl.java:43)\n\tat java.lang.reflect.Method.invoke(Method.java:568)\n'
{ dd_rows IllegalStateException "$AF_REFLECT"$'\tat com.acme.PaymentService.pay(PaymentService.java:3@N@)\n' "boom" 4
  dd_rows IllegalStateException "$AF_REFLECT"$'\tat com.acme.RefundService.refund(RefundService.java:5@N@)\n' "boom" 4; } | dd_write
assert_eq "2" "$(dd_sigs | grep -c .)" "reflection wrapper frames are skipped when there is no cause chain"
pass "datadog skips wrapper frames without a cause chain"

# error.stack이 비고 message에만 스택이 있으면 headline이 같아도 message 스택의 Caused by로 가른다.
AF_MSG_HEAD=$'Failed to process order\n\tat org.springframework.kafka.listener.KafkaMessageListenerContainer$ListenerConsumer.decorateException(KafkaMessageListenerContainer.java:2923)\n'
{ dd_rows "" "" "$AF_MSG_HEAD"$'Caused by: com.acme.DataNotFoundException: order @N@ not found\n\tat com.acme.OrderService.find(OrderService.java:4@N@)\n' 4
  dd_rows "" "" "$AF_MSG_HEAD"$'Caused by: java.lang.NullPointerException: s is null\n\tat com.acme.OrderService.pay(OrderService.java:7@N@)\n' 4; } | dd_write
assert_eq "2" "$(dd_sigs | grep -c .)" "a stack carried only in the message is split by its cause"
pass "datadog reads the cause from a stack inside the message"

# headline이 200자를 넘어도 제목 끝의 근본 예외 조각은 잘리지 않는다 — headline 쪽만 줄인다.
AF_LONG_HEAD="KafkaDltHandler:44: [DLT] topic='orders-dlt' | stacktraceErrorMessage='$(printf 'x%.0s' {1..220})'"
dd_rows "" "" "$AF_LONG_HEAD"$'\n\tat com.acme.KafkaDltHandler.on(KafkaDltHandler.java:44)\nCaused by: java.lang.NullPointerException: s is null\n\tat com.acme.OrderService.pay(OrderService.java:7@N@)\n' 4 | dd_write
AF_LONG_TITLE="$(dd_titles)"
assert_contains "$AF_LONG_TITLE" " → NullPointerException: s is null" "a long headline keeps the root cause at the end of the title"
# ${#}는 C locale에서 바이트를 세 → 때문에 202가 된다. 문자 수는 jq로 잰다(#840).
assert_eq "200" "$(printf '%s' "$AF_LONG_TITLE" | jq -Rs 'length')" "a long headline title is cut to 200 characters"
pass "datadog trims the headline, not the root cause, in a long title"

# 옛 규칙 해시(수정 전 코드가 래퍼 로그 둘을 묶던 시그니처의 해시, 리터럴로 고정): 이 해시를 가진 옛 meta로도 갈라진 묶음의 재발을 센다.
AF_V1_HASH="5c00be512f99d457"
printf '%s\n' "$AF_KAFKA_FIX" | dd_write
AF_V1_META="$(jq -cn --arg h "$AF_V1_HASH" '{kind:"ListenerExecutionFailedException",service:"api",hash:$h}')"
jq '{data:(.[4:8] | map(.attributes.timestamp = "2999-01-01T00:00:00Z"))}' <<<"$AF_KAFKA_FIX" >"$AF_STUB/dd-count.json"
assert_eq "true|4" "$(af_fetch count --root "$AF_REPO" --meta "$AF_V1_META" --since 2026-10-29T00:00:00Z | jq -r '"\(.seen)|\(.count)"')" "a v1 meta without rule still finds a recurrence in a split group"
assert_eq "2|$AF_V1_HASH|$AF_V1_HASH" "$(dd_sigs | jq -sr '"\(map(.meta.rule) | unique | join(","))|\(.[0].meta.legacy_hash)|\(.[1].meta.legacy_hash)"')" "new candidates carry rule 2 and the v1 hash they came from"
pass "datadog v1 hashes still match and v2 candidates remember them"

# 옛 시그니처가 검증 중(verifying)이고 갈라진 묶음 하나가 재발하면 재발(regressed)이다 — 해결로 넘어가지 않는다.
AF_OLD_SIG="datadog:$AF_V1_HASH"
mkdir -p "$AF_DATA/autofix/p-af-svc"
jq -n --arg s "$AF_OLD_SIG" --argjson meta "$AF_V1_META" '{project:"af-svc",signatures:{($s):{status:"verifying",title:"ListenerExecutionFailedException: order 0 failed",
  attempts:1,fails:0,pr:"https://github.com/acme/svc/pull/7",merged_at:"2026-10-01T00:00:00Z",deployed_at:"2026-10-01T00:00:00Z",
  provider:"datadog",meta:$meta,baseline:{count:8,window_hours:24}}}}' >"$AF_DATA/autofix/p-af-svc/state.json"
af_auto verify --project af-svc
assert_eq "regressed" "$(af_sig '.status' "$AF_OLD_SIG")" "a recurrence of one split group regresses the v1 signature"
pass "verify regresses a v1 signature when a split group recurs"

# 옛 시그니처에 PR이 열려 있으면 갈라진 새 시그니처는 새 에러가 아니라 같은 수정에 연결된 후보이고, sweep은 그것을 실행하지 않는다.
af_state ".signatures[\"$AF_OLD_SIG\"].status = \"pr_open\""
jq -n '{state:"open"}' >"$AF_STUB/pr-state.json"
AF_LINKED="$(af_auto candidates --project af-svc)"
assert_eq "2" "$(printf '%s\n' "$AF_LINKED" | grep -c .)" "both split signatures are candidates"
assert_eq "linked|linked" "$(jq -r '.reason' <<<"$AF_LINKED" | paste -sd'|' -)" "split signatures are linked, not new"
assert_eq "$AF_OLD_SIG" "$(jq -r '.linked_to' <<<"$AF_LINKED" | sort -u)" "linked candidates point at the v1 signature"
AF_BEFORE="$(cat "$AF_STUB/agent-count" 2>/dev/null || echo 0)"
af_auto sweep
assert_eq "$AF_BEFORE" "$(cat "$AF_STUB/agent-count" 2>/dev/null || echo 0)" "sweep does not launch a fix for a linked candidate"
assert_eq "1" "$(af_sig '.key_rule' "$AF_OLD_SIG")" "status shows a v1 signature as key rule 1"
pass "linked candidates follow an open PR of the v1 signature"

finish_tests
