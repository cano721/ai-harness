#!/usr/bin/env bash
# shellcheck disable=SC2016  # 마크다운 백틱 문구를 문자 그대로 쓴다
# 회귀 테스트 — 정책 문서 검사 스크립트(#1226): 절 번호·목차·참조 맞추기, 값 보존, 새 미정 표기
# 다루는 파일: scripts/policy-doc.py
# 실행: bash tests/run.sh policy-doc
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PD="$TEST_TMP/policy-doc"
mkdir -p "$PD"
PD_OUT=""
PD_RC=0
# 출력(stdout+stderr)은 PD_OUT, 종료 코드는 PD_RC에 남긴다.
pd() { # args...
  PD_RC=0
  PD_OUT="$(python3 -I -B "$ROOT/scripts/policy-doc.py" "$@" 2>&1)" || PD_RC=$?
}
# 앞뒤 문장 한 줄씩으로 values를 돌린다. 나머지 인자는 그대로 넘긴다.
pd_values() { # before after [args...]
  printf '%s\n' "$1" > "$PD/vb.md"
  printf '%s\n' "$2" > "$PD/va.md"
  shift 2
  pd values --before "$PD/vb.md" --after "$PD/va.md" "$@"
}
assert_same_file() { # expected actual description
  cmp -s "$1" "$2" || fail "$3 ($(diff "$1" "$2" | head -20))"
}

# U1~U3(#1226): 미정 위치를 다른 문서로 정한 저장소의 정책 본문에 새 표기가 생기면 잡는다.
printf '## 1. 환불\n\n미정산 금액은 제외한다.\n미정의 상태는 없다.\n' > "$PD/u-clean.md"
pd undecided --after "$PD/u-clean.md"
assert_eq 0 "$PD_RC" "undecided ignores 미정산 and 미정의"
for line in "금액은 미정" "수수료는 미정이다." "미정인 항목" "기한 TBD" "TODO: 기한"; do
  { cat "$PD/u-clean.md"; printf '%s\n' "$line"; } > "$PD/u-new.md"
  pd undecided --before "$PD/u-clean.md" --after "$PD/u-new.md"
  assert_eq 1 "$PD_RC" "undecided reports a new marker: $line"
  assert_contains "$PD_OUT" "$PD/u-new.md:5" "undecided names the file and line: $line"
done
pd undecided --after "$PD/u-new.md"
assert_eq 1 "$PD_RC" "undecided without --before reports every marker"
printf '## 2. 환불\n\n### 2.1 수수료 미정\n\n§ 2.1은 미정이다.\n' > "$PD/u-b.md"
printf '## 3. 환불\n\n### 3.1 수수료 미정\n\n§ 3.1은 미정이다.\n' > "$PD/u-a.md"
pd undecided --before "$PD/u-b.md" --after "$PD/u-a.md"
assert_eq 0 "$PD_RC" "undecided treats a line whose section number changed as the same line"
printf '§ 3.1은 미정이다.\n' >> "$PD/u-a.md"
pd undecided --before "$PD/u-b.md" --after "$PD/u-a.md"
assert_eq 1 "$PD_RC" "undecided counts one more copy of an old marker line as new"
printf '금액: 추후 결정\n' > "$PD/u-m.md"
pd undecided --after "$PD/u-m.md" --marker "추후 결정"
assert_eq 1 "$PD_RC" "undecided accepts a team marker"
pass "policy-doc undecided reports only markers the proposal added (#1226)"

# R1(#1226): 중간에 넣은 99. 절이 자리 번호를 받고, 목차·§·N절·앵커가 함께 바뀐다. 기본은 diff만 낸다.
cat > "$PD/r1.md" <<'MD'
# 환불 정책

## 목차

- [1. 목적](#1-목적)
  - [1.1 배경](#11-배경)
- [2. 환불](#2-환불)
  - [2.1 기한](#21-기한)

## 1. 목적

§ 2.1과 2절, §2를 따른다. 새 대상은 § 99에 있다. § 2~2.1 범위.

### 1.1 배경

[기한](#21-기한)과 [2.1 기한](#21-기한)을 본다.

## 99. 대상

회원.

### 98. 예외

없다.

## 2. 환불

### 2.1 기한

3일 이내.
MD
cat > "$PD/r1-want.md" <<'MD'
# 환불 정책

## 목차

- [1. 목적](#1-목적)
  - [1.1 배경](#11-배경)
- [2. 대상](#2-대상)
  - [2.1 예외](#21-예외)
- [3. 환불](#3-환불)
  - [3.1 기한](#31-기한)

## 1. 목적

§ 3.1과 3절, §3를 따른다. 새 대상은 § 2에 있다. § 3~3.1 범위.

### 1.1 배경

[기한](#31-기한)과 [3.1 기한](#31-기한)을 본다.

## 2. 대상

회원.

### 2.1 예외

없다.

## 3. 환불

### 3.1 기한

3일 이내.
MD
cp "$PD/r1.md" "$PD/r1-orig.md"
pd renumber "$PD/r1.md"
assert_eq 1 "$PD_RC" "renumber preview reports pending changes"
assert_contains "$PD_OUT" "+## 2. 대상" "renumber preview prints a diff"
assert_contains "$PD_OUT" "-## 99. 대상" "renumber preview shows the placeholder number"
assert_same_file "$PD/r1-orig.md" "$PD/r1.md" "renumber preview leaves the file untouched"
pass "policy-doc renumber previews number, contents, and reference changes without writing (#1226)"

# R2(#1226): --write만 파일을 고치고, 두 번째 실행은 바꿀 것이 없다. 줄바꿈과 파일 끝도 그대로다.
pd renumber "$PD/r1.md" --write
assert_eq 0 "$PD_RC" "renumber --write succeeds"
assert_same_file "$PD/r1-want.md" "$PD/r1.md" "renumber --write aligns numbers, contents, and references"
pd renumber "$PD/r1.md"
assert_eq "0:" "$PD_RC:$PD_OUT" "renumber is idempotent"
printf '# 정책\r\n\r\n## 1. 목적\r\n\r\n§ 3 참고\r\n\r\n## 3. 환불\r\n\r\n끝' > "$PD/crlf.md"
printf '# 정책\r\n\r\n## 1. 목적\r\n\r\n§ 2 참고\r\n\r\n## 2. 환불\r\n\r\n끝' > "$PD/crlf-want.md"
pd renumber "$PD/crlf.md" --write
assert_same_file "$PD/crlf-want.md" "$PD/crlf.md" "renumber keeps CRLF and a missing final newline"
# 목차 모양: 번호가 목록 표시이고 링크가 없는 한 단계 목차는 그 모양과 깊이를 지킨다.
printf '## Contents\n\n1. 목적\n2. 환불\n\n## 1. 목적\n\n### 1.1 배경\n\n## 99. 대상\n\n## 2. 환불\n' > "$PD/toc.md"
printf '## Contents\n\n1. 목적\n2. 대상\n3. 환불\n\n## 1. 목적\n\n### 1.1 배경\n\n## 2. 대상\n\n## 3. 환불\n' > "$PD/toc-want.md"
pd renumber "$PD/toc.md" --write
assert_same_file "$PD/toc-want.md" "$PD/toc.md" "renumber keeps the contents depth and link style"
printf '## 1. 목적\n\n본문\n' > "$PD/notoc.md"
pd renumber "$PD/notoc.md"
assert_eq "0:" "$PD_RC:$PD_OUT" "renumber does not add a contents section"
pass "policy-doc renumber --write is idempotent and keeps line endings and contents style (#1226)"

# R3(#1226): 확정할 수 없으면 --write여도 쓰지 않는다. 추측으로 참조를 바꾸면 정책 뜻이 달라진다.
printf '## 1. 목적\n\n§ 7을 따른다.\n\n## 3. 환불\n' > "$PD/r3-ref.md"
printf '## 1. 목적\n\n[없음](#7-없음)\n\n## 3. 환불\n' > "$PD/r3-anchor.md"
printf '## 1. 목적\n\n## 1. 환불\n\n## 3. 대상\n' > "$PD/r3-dup.md"
for c in ref anchor dup; do
  cp "$PD/r3-$c.md" "$PD/r3-orig.md"
  pd renumber "$PD/r3-$c.md" --write
  assert_eq 3 "$PD_RC" "renumber stops on an unresolved $c"
  assert_contains "$PD_OUT" "$PD/r3-$c.md:3" "renumber names the line of the unresolved $c"
  assert_same_file "$PD/r3-orig.md" "$PD/r3-$c.md" "renumber leaves the file untouched on an unresolved $c"
done
pass "policy-doc renumber refuses to write when a reference or number is ambiguous (#1226)"

# R4(#1226): 코드 울타리, 다른 문서의 절, 법령식 '제3절', 연도 제목은 이 문서의 절이 아니다.
cat > "$PD/r4.md" <<'MD'
## 2026 정책

## 2026. 시행

## 1. 목적

`[예](#9-예)` other.md § 3, `docs/other.md` §3, [다른 정책](other.md#3-환불) 3절, [§ 3](other.md), 제3절, 24절기.

```md
## 3. 예시
§ 9
```

## 3. 환불
MD
sed 's/^## 3\. 환불/## 2. 환불/' "$PD/r4.md" > "$PD/r4-want.md"
pd renumber "$PD/r4.md" --write
assert_eq 0 "$PD_RC" "renumber accepts references to other documents"
assert_same_file "$PD/r4-want.md" "$PD/r4.md" "renumber leaves fences, other documents, and years alone"
pass "policy-doc renumber leaves fences, other documents, and unnumbered headings alone (#1226)"

# V1(#1226): 표현만 다듬은 문장은 통과한다.
pd_values "결제 금액이 1,000원 이상이면 환불할 수 없다." "결제 금액 1000 원 이상은 환불이 불가하다."
assert_eq "0:" "$PD_RC:$PD_OUT" "values ignores thousands separators, unit spacing, and negation wording"
pd_values "두 번까지 바꿀 수 있다. 잘못된 요청" "2번까지 변경한다. 틀린 요청"
assert_eq "0:" "$PD_RC:$PD_OUT" "values reads counted Korean numerals as numbers"
# 같은 값을 고유어로 쓰거나 숫자로 쓴 차이, 뒤와 후의 차이는 표현일 뿐이다. 안전·충전·최소화의 글자는 조건이 아니다.
while IFS='|' read -r before after; do
  pd_values "$before" "$after"
  assert_eq "0:" "$PD_RC:$PD_OUT" "values passes: $before -> $after"
done <<'CASES'
하루 세 번|1일 3번
열흘 안에 신청한다|10일 안에 신청한다
보름 안에, 열이틀 안에|15일 안에, 12일 안에
스무 명, 서른두 명|20명, 32명
스물네 시간 뒤|24시간 후
3일전까지 신청한다|3일 전까지 신청한다
안전한 충전 방식으로 부담을 최소화한다|편리한 결제 방식으로 부담을 줄인다
하루빨리 최대한 알린다|되도록 알린다
할인율 .5%|할인율 0.5%
신청한다.5일 안에 낸다|신청한다. 5일 안에 낸다
OAuth2 로그인|`OAuth2` 로그인
tier1은 3 MB, x1,000 적립|tier1이 3MB, x1000 적립
두 번밖에 못 쓴다|2번만 쓰지 못한다
상품이 두 개면 받는다|상품이 2개라면 받는다
두 달간은 무료다|2 달 동안 무료다
5만 원어치만 산다|5만원만 산다
회원에게 한시적으로 준다|회원에게 잠시 준다
한 회원이 쓴다|회원이 쓴다
세분화한 기준|나눈 기준
## 1.2 개요|## 1.2 소개
§ 3 일반 규정을 본다|§ 3 규정을 본다
전체 회원, 전화 문의, 후기|모든 회원, 유선 문의, 리뷰
within 3 days|in 3days
a 30-day window|a 30 day period
100 유로 이상이다|100유로 이상이면
5만 이상이면|5만이상인 경우
3  박스를 보낸다|3박스만 보낸다
3 영업 일 안에|3영업일 안에
한도는 10 입니다|한도는 10이다
UTF-8 인코딩|UTF-8 방식
2026-12-17 시행, 18:00 마감|2026-12-17 적용, 18:00 종료
- [1.1 배경](#11-배경)|- [1.1 소개](#11-소개)
CASES
pass "policy-doc values passes edits that keep every value (#1226)"

# V2~V4(#1226): 숫자·단위·조건·부정·고유 명칭이 달라지면 실패한다. 줄마다 `앞|뒤|--term 값`.
while IFS='|' read -r before after term; do
  if [ -n "$term" ]; then pd_values "$before" "$after" --term "$term"; else pd_values "$before" "$after"; fi
  assert_eq 1 "$PD_RC" "values fails: $before -> $after"
  assert_contains "$PD_OUT" "vb.md:1" "values names the line before: $before"
  assert_contains "$PD_OUT" "va.md:1" "values names the line after: $after"
done <<'CASES'
3일 안에 신청한다|5일 안에 신청한다|
3일 안에 신청한다|3주 안에 신청한다|
3일 안에 신청한다|3영업일 안에 신청한다|
3박스를 보낸다|3상자를 보낸다|
두 번 바꾼다|세 번 바꾼다|
할인율 5%|할인율 -5%|
할인율 1.5%|할인율 15%|
3일 이상 지나면|3일 초과 지나면|
환불이 가능하다|환불이 불가하다|
신청하면 된다|신청하면 안 된다|
카드 또는 현금|카드와 현금|
`refund_fee`를 쓴다|`refund_rate`를 쓴다|
'무료 회원'만 쓴다|'일반 회원'만 쓴다|
「환불 약관」을 본다|「이용 약관」을 본다|
SmartPay로 낸다|EasyPay로 낸다|
무료 회원은 낸다|일반 회원은 낸다|무료 회원
열흘 안에 신청한다|이틀 안에 신청한다|
이틀치를 준다|사흘치를 준다|
하루 세 번 쓴다|이틀 세 번 쓴다|
보름 안에 신청한다|열흘 안에 신청한다|
스무 명까지 받는다|서른 명까지 받는다|
열두 개를 준다|열세 개를 준다|
두 잔을 준다|세 잔을 준다|
이용일 3일 전|이용일 3일 후|
이용일 3일 전까지|이용일 3일 후까지|
이용일 3일전까지|이용일 3일후까지|
이용일 이틀 전에|이용일 이틀 뒤에|
결제 전에 바꾼다|결제 후에 바꾼다|
이용 직전 취소|이용 직후 취소|
최대 3개|최소 3개|
최대한도 3개|최소한도 3개|
최고 5만 원|최저 5만 원|
오전 9시|오후 9시|
앱 v1.2부터 쓴다|앱 v1.3부터 쓴다|
tier1 회원 한도|tier2 회원 한도|
tier1 회원 한도|tier2 회원 한도|tier
android14 이상|android15 이상|
level2 회원만|level3 회원만|
x2 적립|x3 적립|
x2배 적립|x2회 적립|
10x20 크기|10x30 크기|
1h30m 안에|1h40m 안에|
등급_1 회원|등급_2 회원|
할인율 .5%|할인율 .7%|
할인율 .5%|할인율 5%|
할인율 -.5%|할인율 .5%|
OAuth2로 로그인|OpenID2로 로그인|
OAuth2로 로그인|OAuth3로 로그인|
쿠폰은 두 번밖에 쓸 수 있다|쿠폰은 세 번밖에 쓸 수 있다|
회원 두 명에게만 준다|회원 세 명에게만 준다|
상품이 두 개라면 받는다|상품이 세 개라면 받는다|
두 명씩만 들어간다|세 명씩만 들어간다|
기회는 두 번뿐이다|기회는 세 번뿐이다|
두 번이거나 그보다 적다|세 번이거나 그보다 적다|
두 개하고 덤을 준다|세 개하고 덤을 준다|
두 달치를 준다|세 달치를 준다|
두번밖에 못 쓴다|세번밖에 못 쓴다|
두 번이랬다가 바꾼다|세 번이랬다가 바꾼다|
두 회원만 쓴다|세 회원만 쓴다|
두 달간은 무료다|세 달간은 무료다|
두 달간은 무료다|두 주간은 무료다|
두 달까지|두 달러까지|
3 일간은 무료다|3 주간은 무료다|
3 개월간은 무료다|3 년간은 무료다|
3 일이랬다가 바꾼다|3 주랬다가 바꾼다|
3 달 안에|3 달러 안에|
5만 원권만 받는다|5만 달러권만 받는다|
결제 전에만 바꾼다|결제 후에만 바꾼다|
결제 전이라면 바꾼다|결제 후라면 바꾼다|
결제 전엔 바꾼다|결제 후엔 바꾼다|
기한은 결제 전이에요|기한은 결제 후예요|
이용일 3일 전에만|이용일 3일 후에만|
이용일 3일전에만|이용일 3일후에만|
Refunds are accepted within 3 days.|Refunds are accepted within 3 weeks.|
within 24 hours of purchase|within 24 months of purchase|
within 3 business days|within 3 calendar days|
within 3 business days|within 3 business hours|
for 3 or more days|for 3 or more weeks|
a 30-day window|a 30-week window|
up to 5 seats|up to 5 devices|
수수료는 100 유로 이상이다.|수수료는 100 엔 이상이다.|
수수료는 100 엔이다|수수료는 100 이다|
수수료는 5만 유로 이상이다|수수료는 5만 엔 이상이다|
수수료는 5만 pounds|수수료는 5만 francs|
5만 이상이면|5 이상이면|
화물은 10 톤까지 싣는다.|화물은 10 파운드까지 싣는다.|
대상은 3 학년이다.|대상은 3 학기이다.|
첨부는 10 바이트 이하|첨부는 10 메가바이트 이하|
3 항목까지 고른다|3 세션까지 고른다|
3 영업 일 안에|3 영업 주 안에|
## 3 학년 대상|## 3 학기 대상|
3-5 톤까지|3-5 파운드까지|
면적 10 ㎡|면적 10 ㎥|
면적 10 m²|부피 10 m³|
100 € 이상|100 £ 이상|
CASES
pass "policy-doc values fails when a number, unit, condition, or name changes (#1226)"

# V5(#1226): 값의 집합은 같아도 대상이 맞바뀌면 실패한다.
pd_values "회원은 3일, 비회원은 5일이다." "회원은 5일, 비회원은 3일이다."
assert_eq 1 "$PD_RC" "values fails when two values are swapped"
pass "policy-doc values compares values in order, not as a set (#1226)"

# E1(#1226): 인자 오류와 읽을 수 없는 파일은 exit 2, 사유는 stderr.
printf '\377\376' > "$PD/bad.md"
pd_usage() { # description args...
  local d="$1" rc=0 err
  shift
  err="$(python3 -I -B "$ROOT/scripts/policy-doc.py" "$@" 2>&1 >/dev/null)" || rc=$?
  assert_eq 2 "$rc" "$d exits 2"
  [ -n "$err" ] || fail "$d explains itself on stderr"
}
pd_usage "no command"
pd_usage "renumber without a file" renumber
pd_usage "values without --after" values --before "$PD/vb.md"
pd_usage "undecided without --after" undecided
pd_usage "an empty term" values --before "$PD/vb.md" --after "$PD/va.md" --term ""
pd_usage "a missing file" renumber "$PD/none.md"
pd_usage "a missing before file" undecided --before "$PD/none.md" --after "$PD/va.md"
pd_usage "a file that is not UTF-8" renumber "$PD/bad.md"
assert_contains "$(python3 -I -B "$ROOT/scripts/policy-doc.py" values --help)" "--term" "values help names --term for unmarked Korean names"
assert_contains "$(python3 -I -B "$ROOT/scripts/policy-doc.py" values --help | tr -d ' \n')" "그밖의한글수" "values help states which numbers and conditions it cannot read"
assert_contains "$(python3 -I -B "$ROOT/scripts/policy-doc.py" values --help | tr -d ' \n')" "바로뒤낱말" "values help states how it reads a unit after a number"
pass "policy-doc exits 2 with a reason on bad arguments and unreadable files (#1226)"

finish_tests
