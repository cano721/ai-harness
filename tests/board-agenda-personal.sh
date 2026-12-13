#!/usr/bin/env bash
# 회귀 테스트 — 보드 '내 일정' 할 일·답할 것 업무/개인 구분(#734):
# 어댑터 personal 정규화, personal.json 사용자 지정(우선순위·정리), POST /agenda/personal, agenda summary,
# 화면의 '개인' 칩·[개인으로]/[업무로] 버튼·[전체|업무|개인] 필터(JS), 문서·CHANGELOG 조각.
# 실행: bash tests/run.sh board-agenda-personal
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AP_TPLF="$ROOT/scripts/board/template.html"

# 1. 어댑터 계약: personal은 todo·reply의 bool만 받고, 그 밖의 값·event의 personal은 필드만 버린다.
AP_OUT="$(python3 -I -c '
import json, sys
sys.path.insert(0, sys.argv[1])
import agenda
rows = [
    {"id": "a", "kind": "todo", "title": "t", "personal": True},
    {"id": "b", "kind": "todo", "title": "t", "personal": False},
    {"id": "c", "kind": "todo", "title": "t", "personal": "yes"},
    {"id": "d", "kind": "todo", "title": "t", "personal": 1},
    {"id": "e", "kind": "todo", "title": "t", "personal": None},
    {"id": "f", "kind": "reply", "title": "t", "personal": True},
    {"id": "g", "kind": "event", "title": "t", "personal": True},
    {"id": "h", "kind": "todo", "title": "t"},
]
print(" ".join("%s=%s" % (r["id"], json.dumps(agenda._normalize(r, "s").get("personal", "-"))) for r in rows))
' "$ROOT/scripts/board")"
assert_eq 'a=true b=false c="-" d="-" e="-" f=true g="-" h="-"' "$AP_OUT" "personal keeps only booleans on to-dos and replies"
pass "agenda normalizes the personal field"

# 서버: 격리 보드에 split(personal fixture) 소스를 연결한다.
AP_T="$TEST_TMP/board-agenda-personal"
AP_DATA="$AP_T/data"
AP_PJ="$AP_DATA/board/agenda/personal.json"
mkdir -p "$AP_T/bin" "$AP_DATA" "$HM_CLAUDE_SKILLS_DIR" "$HM_CODEX_SKILLS_DIR"
cp -R "$ROOT/tests/fixtures/agenda/skills/split" "$HM_CLAUDE_SKILLS_DIR/"
# 보드 상태 수집이 실제 claude·orca를 부르지 않게 가짜를 둔다.
cat >"$AP_T/bin/claude" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == agents ]]; then echo "[]"; exit 0; fi
exit 1
EOF
cat >"$AP_T/bin/orca" <<'EOF'
#!/usr/bin/env bash
echo '{"ok":true,"result":{"runs":[],"workers":[]}}'
EOF
chmod +x "$AP_T/bin/claude" "$AP_T/bin/orca"
AP_PORT="$(free_port)"
ap_board() {
  env -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN JIRA_BASE_URL= \
    PATH="$AP_T/bin:$PATH" HARNESS_METRICS_DIR="$AP_DATA" HARNESS_CLAUDE_PROJECTS_DIR="$AP_T/projects" \
    HARNESS_CLAUDE_SETTINGS="$AP_T/settings.json" BOARD_PORT="$AP_PORT" BOARD_NO_BROWSER=1 BOARD_IDLE_EXIT=0 \
    BOARD_AGENDA_FETCH_TIMEOUT=4 bash "$ROOT/scripts/board/board.sh" "$@"
}
AP_URL="$(ap_board open | jq -r '.url')"
AP_TOKEN="${AP_URL#*t=}"
AP_BASE="http://127.0.0.1:$AP_PORT"
track_test_process "$(jq -r '.pid' "$AP_DATA/board/server.json")"
ap_get() { curl -s "$AP_BASE/agenda?t=$AP_TOKEN"; }
ap_post() { # 동작 본문(JSON) → "본문\n상태 코드"
  curl -s -w '\n%{http_code}' -X POST -H "Origin: $AP_BASE" -d "$(jq -cn --arg t "$AP_TOKEN" --argjson b "$2" '$b + {t: $t}')" "$AP_BASE/agenda/$1"
}
ap_code() { tail -n 1 <<<"$1"; }
ap_body() { sed '$d' <<<"$1"; }
ap_wait() { # jq 조건 — 참이 될 때까지 /agenda를 다시 읽는다(최대 15초)
  local out=""
  for _ in $(seq 1 75); do
    out="$(ap_get)"
    if jq -e "$1" >/dev/null 2>&1 <<<"$out"; then printf '%s' "$out"; return 0; fi
    sleep 0.2
  done
  printf '%s' "$out"
  return 1
}
# 항목 하나의 personal(없으면 "-") — "kind:id=값"
ap_flag() { jq -r --arg k "$2" --arg i "$3" '.items[$k][] | select(.id == $i) | (.personal | if . == null then "-" else tostring end)' <<<"$1"; }

ap_post connect '{"source":"split"}' >/dev/null
AP_ST="$(ap_wait '[.items.todo[] | select(.source == "split")] | length == 3')" || fail "split connects and fetches its to-dos"

# AC1: 최종값 — 어댑터 true는 true, 필드 없음·잘못된 값은 false, reply도, event에는 키가 없다.
assert_eq "true false false true -" "$(ap_flag "$AP_ST" todo p1) $(ap_flag "$AP_ST" todo w1) $(ap_flag "$AP_ST" todo x1) $(ap_flag "$AP_ST" reply r1) $(ap_flag "$AP_ST" event e1)" \
  "GET /agenda carries the final personal value on to-dos and replies only"
pass "agenda state carries personal on to-dos and replies"

# AC2: agenda summary도 할 일·답할 것에 같은 최종값을 싣는다.
AP_SUM="$(ap_board agenda summary)"
assert_eq "true false false|true" "$(jq -r '(.todos | map(select(.source == "split") | {(.id): .personal}) | add) as $t | "\($t.p1) \($t.w1) \($t.x1)|\(.replies[] | select(.id == "r1") | .personal)"' <<<"$AP_SUM")" \
  "agenda summary carries personal on to-dos and replies"
case "$(jq -c '.events_today' <<<"$AP_SUM")" in *personal*) fail "agenda summary has no personal on events" ;; esac
pass "agenda summary carries personal"

# AC3: 업무 할 일 w1을 개인으로 — 200, 최종값 true, personal.json {"split":{"w1":true}} 600.
AP_RES="$(ap_post personal '{"source":"split","id":"w1","personal":true}')"
assert_eq "200|true|true" "$(ap_code "$AP_RES")|$(ap_body "$AP_RES" | jq -r '"\(.ok)|\(.personal)"')" "marking a work to-do personal answers ok"
[ -n "$(ap_body "$AP_RES" | jq -r '.message // empty')" ] || fail "the personal answer has a message"
assert_eq "true" "$(ap_flag "$(ap_get)" todo w1)" "w1 reads as personal next time"
assert_eq '{"split":{"w1":true}}' "$(jq -c . "$AP_PJ")" "personal.json keeps the user choice"
assert_eq "600" "$(filemode "$AP_PJ")" "personal.json is private"
AP_LOG="$(grep '"agenda_personal"' "$AP_DATA/board/actions.jsonl" | tail -n 1)"
assert_eq "split|true" "$(jq -r '"\(.source)|\(.ok)"' <<<"$AP_LOG")" "the action log keeps the source and result"
case "$AP_LOG" in *"예시"*|*"$AP_TOKEN"*) fail "the action log has no title or token" ;; esac
pass "agenda personal saves a user choice"

# AC4: 사용자 값이 어댑터 값을 이기고, 같아지면 그 항목·빈 source 키를 지운다.
AP_RES="$(ap_post personal '{"source":"split","id":"p1","personal":false}')"
assert_eq "200|false" "$(ap_code "$AP_RES")|$(ap_body "$AP_RES" | jq -r '.personal')" "a user false overrides the adapter true"
assert_eq '{"split":{"w1":true,"p1":false}}' "$(jq -c . "$AP_PJ")" "personal.json keeps the override"
assert_eq "false" "$(ap_flag "$(ap_get)" todo p1)" "p1 reads as work"
ap_post personal '{"source":"split","id":"p1","personal":true}' >/dev/null
assert_eq '{"split":{"w1":true}}' "$(jq -c . "$AP_PJ")" "a choice equal to the adapter value is dropped"
assert_eq "true" "$(ap_flag "$(ap_get)" todo p1)" "p1 is personal again from the adapter"
ap_post personal '{"source":"split","id":"w1","personal":false}' >/dev/null
assert_eq '{}' "$(jq -c . "$AP_PJ")" "an emptied source key is removed"
assert_eq "false" "$(ap_flag "$(ap_get)" todo w1)" "w1 is work again"
pass "agenda personal prefers the user value and drops redundant ones"

# AC5: 직접 적은 할 일(source todo)도 같은 방식, 지우면 personal.json에서도 빠진다.
AP_TID="$(ap_board todo add 장보기)"
AP_RES="$(ap_post personal "{\"source\":\"todo\",\"id\":\"$AP_TID\",\"personal\":true}")"
assert_eq "200" "$(ap_code "$AP_RES")" "a local to-do can be marked personal"
assert_eq "true|true" "$(jq -r --arg i "$AP_TID" '.items.todo[] | select(.id == $i) | "\(.local)|\(.personal)"' <<<"$(ap_get)")" "the local to-do reads as personal"
assert_eq "true" "$(jq -r --arg i "$AP_TID" '.todo[$i]' "$AP_PJ")" "personal.json keeps the local to-do under todo"
ap_board todo delete "$AP_TID" >/dev/null
assert_eq "null" "$(jq -c '.todo' "$AP_PJ")" "deleting the local to-do drops its personal choice"
pass "agenda personal works for local to-dos and forgets deleted ones"

# 어댑터 delete가 성공해도 그 항목의 사용자 값을 지운다.
ap_post personal '{"source":"split","id":"x1","personal":true}' >/dev/null
assert_eq "true" "$(jq -r '.split.x1' "$AP_PJ")" "x1 is marked personal"
AP_RES="$(ap_post delete '{"source":"split","id":"x1"}')"
assert_eq "200|true" "$(ap_code "$AP_RES")|$(ap_body "$AP_RES" | jq -r '.ok')" "the adapter deletes x1"
assert_eq "delete x1" "$(cat "$AP_DATA/fixture-split/calls")" "the adapter delete got the id"
assert_eq '{}' "$(jq -c . "$AP_PJ")" "deleting an adapter item drops its personal choice"
pass "agenda delete forgets the personal choice"

# AC6: 거부 — 없는 항목 404, event 400, bool 아님 400, 토큰·Origin·Host가 틀리면 기존 agenda POST와 같은 거부.
AP_BEFORE="$(cat "$AP_PJ")"
assert_eq "404" "$(ap_code "$(ap_post personal '{"source":"nope","id":"w1","personal":true}')")" "an unknown source is 404"
assert_eq "404" "$(ap_code "$(ap_post personal '{"source":"split","id":"zz","personal":true}')")" "an unknown item is 404"
assert_eq "404" "$(ap_code "$(ap_post personal '{"source":"todo","id":"zz","personal":true}')")" "an unknown local to-do is 404"
AP_RES="$(ap_post personal '{"source":"split","id":"e1","personal":true}')"
assert_eq "400|일정은 업무/개인을 나누지 않습니다." "$(ap_code "$AP_RES")|$(ap_body "$AP_RES" | jq -r '.message')" "an event is 400"
assert_eq "400" "$(ap_code "$(ap_post personal '{"source":"split","id":"w1","personal":"yes"}')")" "a non-boolean personal is 400"
assert_eq "400" "$(ap_code "$(ap_post personal '{"source":"split","id":"w1"}')")" "a missing personal is 400"
AP_BODY='{"source":"split","id":"w1","personal":true}'
assert_eq "403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Origin: $AP_BASE" -d "$AP_BODY" "$AP_BASE/agenda/personal")" "no token is refused"
assert_eq "403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Origin: http://evil.example.com" -d "$(jq -cn --arg t "$AP_TOKEN" --argjson b "$AP_BODY" '$b + {t: $t}')" "$AP_BASE/agenda/personal")" "a wrong origin is refused"
assert_eq "403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Host: evil.example.com" -H "Origin: $AP_BASE" -d "$(jq -cn --arg t "$AP_TOKEN" --argjson b "$AP_BODY" '$b + {t: $t}')" "$AP_BASE/agenda/personal")" "a wrong host is refused"
assert_eq "$AP_BEFORE" "$(cat "$AP_PJ")" "refused requests leave personal.json alone"
pass "agenda personal refuses bad requests"

# AC7: 개인 할 일을 완료해도 completed.json에 personal이 남지 않는다.
AP_RES="$(ap_post 'done' '{"source":"split","id":"p1"}')"
assert_eq "200|true" "$(ap_code "$AP_RES")|$(ap_body "$AP_RES" | jq -r '.ok')" "p1 is done"
assert_eq "p1|false" "$(jq -r '.items[] | select(.id == "p1") | "\(.id)|\(has("personal"))"' "$AP_DATA/board/agenda/completed.json")" "the completed row has no personal"
pass "agenda completed rows drop personal"

ap_board stop >/dev/null

# 화면 배치: 칩·버튼·필터 배선.
AP_RENDER="$(sed -n '/function renderAgenda(/,/^  }$/p' "$AP_TPLF")"
assert_contains "$AP_RENDER" "agPersonalPick(todos)" "the personal pick looks at all open to-dos"
assert_contains "$AP_RENDER" "agPersonalFilter(pcur)" "the personal filter is drawn"
AP_ORDER="$(grep -n "agSection('reply'\|agPersonalFilter(pcur)\|agSection('fresh'" <<<"$AP_RENDER" | cut -d: -f1 | tr '\n' ' ')"
read -r AP_R AP_F AP_N <<<"$AP_ORDER"
if [ -z "$AP_N" ] || ! ((AP_R < AP_F && AP_F < AP_N)); then
  fail "the personal filter sits after replies and before the to-do sections (lines: $AP_ORDER)"
fi
assert_contains "$(<"$AP_TPLF")" "toast(agPersonalAfterAdd(agSourceAfterAdd()), true);" "adding a to-do clears a personal filter that would hide it"
pass "agenda places the personal filter above the to-do sections"

if command -v node >/dev/null 2>&1; then
  AP_FNS="$(sed -n '/function segment(/,/^  }$/p;/function agPersonalPick(/,/^  }$/p;/function agPersonalOf(/,/^  }$/p;/function agPersonalAfterAdd(/,/^  }$/p;/function agPersonalFilter(/,/^  }$/p;/function agPersonalBtn(/,/^  }$/p;/function agTitle(/,/^  }$/p;/function taskRow(/,/^  }$/p' "$AP_TPLF")"
  for AP_W in "function agPersonalPick(" "function agPersonalOf(" "function agPersonalAfterAdd(" "function agPersonalFilter(" "function agPersonalBtn(" "function agTitle(" "function taskRow("; do
    assert_contains "$AP_FNS" "$AP_W" "the template has $AP_W"
  done
  AP_STUB='class E { constructor(t) { this.tag = t; this.attrs = {}; this.children = []; this.dataset = {}; this.hidden = false; this.textContent = ""; this.className = ""; this.id = ""; }
    setAttribute(k, v) { this.attrs[k] = String(v); } getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; } removeAttribute(k) { delete this.attrs[k]; }
    append(...c) { this.children.push(...c.filter((x) => x != null)); } addEventListener() {} }
  const el = (t, c, x) => { const e = new E(t); if (c) e.className = c; if (x != null) e.textContent = x; return e; };
  const icon = (n, c) => el("svg", "ds-icon" + (c ? " " + c : ""));
  const btn = (label, cls, f) => { const b = el("button", "ds-btn" + (cls ? " " + cls : ""), label); if (f) b.onclick = f; return b; };
  const badge = () => el("span", "ds-badge"); const chip = (x) => el("span", "ds-chip", x);
  const all = (n, f, out = []) => { if (n instanceof E) { if (f(n)) out.push(n); n.children.forEach((c) => all(c, f, out)); } return out; };
  let LS = {}; const store = (k, v) => { if (v === undefined) return k in LS ? LS[k] : null; LS[k] = v; return null; };
  let renders = 0; const renderBoard = () => { renders++; };
  const sameVal = (a, b) => String(a ?? "") === String(b ?? "");
  const agExp = new Set(); const agThumbs = () => null;
  const dueInfo = () => null; const agOpenLink = () => null; const agAge = () => ""; const agKey = (it) => it.source + ":" + it.id;
  const agDeleteBtn = () => null; const agFresh = new Set(); let SERVER = true;
  let posts = [], toasts = [], loads = 0, reply = null;
  const post = (path, body) => { posts.push(path + " " + JSON.stringify(body)); return new Promise((res, rej) => { reply = { res, rej }; }); };
  const toast = (m, ok) => { toasts.push((ok ? "ok:" : "fail:") + m); };
  const loadAgenda = (f) => { loads++; };'

  # AC8·AC9: personal 항목에만 '개인' 칩, 서버 보드는 detail 없는 줄도 펼침에 반전 버튼, 정적 보드는 버튼·빈 펼침 없음.
  AP_OUT="$(AP_JS="$AP_STUB
$AP_FNS" node -e 'eval(process.env.AP_JS + `
    const chips = (r) => all(r, (x) => /(^| )ds-chip( |$)/.test(x.className) && x.textContent === "개인").length;
    const pbtn = (r) => all(r, (x) => x.tag === "button" && /b-agtask__personal/.test(x.className));
    const more = (r) => r.children.filter((c) => c.id && c.id.startsWith("agx-")).length;
    const show = (it) => { const r = taskRow(it, 0, {}); const b = pbtn(r); return it.id + ":chip=" + chips(r) + ",btn=" + (b.map((x) => x.textContent).join("/") || "none") + ",more=" + more(r); };
    console.log(show({ source: "split", id: "p1", kind: "todo", title: "개인 일", personal: true }));
    console.log(show({ source: "split", id: "w1", kind: "todo", title: "업무 일", personal: false }));
    console.log(show({ source: "split", id: "r1", kind: "reply", title: "답장", personal: true }));
    console.log(show({ source: "jira", id: "J-1", kind: "todo", title: "상태 있음", status: "진행 중", personal: true }));
    SERVER = false;
    console.log("static " + show({ source: "split", id: "p1", kind: "todo", title: "개인 일", personal: true }));
    console.log("static " + show({ source: "split", id: "d1", kind: "todo", title: "본문", detail: "설명", personal: false }));
    SERVER = true;
    const lead = all(taskRow({ source: "split", id: "p1", kind: "todo", title: "개인 일", personal: true }, 0, {}), (x) => x.className === "b-agtask__lead")[0];
    console.log("lead=" + lead.children.map((c) => c.className.split(" ").slice(-1)[0]).join(","));
    (async () => {
      const r = taskRow({ source: "split", id: "w1", kind: "todo", title: "업무 일", personal: false }, 0, {});
      const b = pbtn(r)[0];
      const p1 = b.onclick(); const p2 = b.onclick();
      console.log("busy=" + b.getAttribute("aria-busy") + " posts=" + posts.join(";"));
      reply.res({ ok: true, personal: true, message: "개인으로 바꿨습니다." }); await p1; await p2;
      console.log("toasts=" + toasts.join("/") + " loads=" + loads + " busy=" + b.getAttribute("aria-busy"));
      const b2 = pbtn(taskRow({ source: "split", id: "p1", kind: "todo", title: "개인 일", personal: true }, 0, {}))[0];
      const p3 = b2.onclick(); console.log("posts=" + posts[1]); reply.res({ ok: false, message: "그 항목을 찾지 못했습니다." }); await p3;
      const p4 = b2.onclick(); reply.rej(new Error("down")); await p4;
      console.log("toasts=" + toasts.slice(1).join("/") + " loads=" + loads + " busy=" + b2.getAttribute("aria-busy"));
    })();
  `)')"
  assert_eq "p1:chip=1,btn=업무로,more=1
w1:chip=0,btn=개인으로,more=1
r1:chip=1,btn=업무로,more=1
J-1:chip=1,btn=업무로,more=1
static p1:chip=1,btn=none,more=0
static d1:chip=0,btn=none,more=1
lead=b-agtask__title,b-agtask__tag
busy=true posts=/agenda/personal {\"source\":\"split\",\"id\":\"w1\",\"personal\":true}
toasts=ok:개인으로 바꿨습니다. loads=1 busy=null
posts=/agenda/personal {\"source\":\"split\",\"id\":\"p1\",\"personal\":false}
toasts=fail:그 항목을 찾지 못했습니다./fail:바꾸지 못했습니다. 보드 서버에 닿지 못했습니다. loads=1 busy=null" "$AP_OUT" "personal rows show a chip and the server board offers a flip button in the expanded area"
  pass "agenda rows show the personal chip and flip button"

  # AC10: 필터 — 개인 할 일이 없으면 ''(필터 없음)로 돌아가 저장값을 지우고, 있으면 저장값을 쓴다. 업무/개인 판정, 추가 뒤 전체로.
  AP_OUT="$(AP_JS="$AP_STUB
$AP_FNS" node -e 'eval(process.env.AP_JS + `
    const todos = [{ id: "a", source: "s", personal: true }, { id: "b", source: "s" }, { id: "c", source: "todo", personal: false }];
    LS = { "hb-ag-personal": "personal" }; console.log("pick=" + agPersonalPick(todos) + " saved=" + LS["hb-ag-personal"]);
    LS = { "hb-ag-personal": "weird" }; console.log("pick=[" + agPersonalPick(todos) + "] saved=[" + LS["hb-ag-personal"] + "]");
    LS = { "hb-ag-personal": "personal" }; console.log("gone=[" + agPersonalPick(todos.slice(1)) + "] saved=[" + LS["hb-ag-personal"] + "]");
    LS = {}; console.log("none=[" + agPersonalPick(todos) + "]");
    console.log("personal=" + todos.filter((it) => agPersonalOf(it, "personal")).map((x) => x.id).join(",") + " work=" + todos.filter((it) => agPersonalOf(it, "work")).map((x) => x.id).join(",") + " all=" + todos.filter((it) => agPersonalOf(it, "")).length);
    const row = agPersonalFilter("work");
    const g = all(row, (x) => x.attrs.role === "radiogroup")[0], lab = all(row, (x) => x.id === g.getAttribute("aria-labelledby"))[0];
    console.log("label=" + lab.className + ":" + lab.textContent + " group=" + g.className);
    const radios = all(row, (x) => x.attrs.role === "radio");
    console.log(radios.map((b) => b.textContent + "=" + b.getAttribute("aria-checked")).join(","));
    radios.find((b) => b.textContent === "개인").onclick(); console.log("saved=" + LS["hb-ag-personal"] + " renders=" + renders);
    for (const v of ["personal", "work", ""]) { LS = { "hb-ag-personal": v }; console.log("add " + (v || "all") + ": " + agPersonalAfterAdd("할 일을 추가했습니다.") + " saved=[" + LS["hb-ag-personal"] + "]"); }
  `)')"
  assert_eq "pick=personal saved=personal
pick=[] saved=[]
gone=[] saved=[]
none=[]
personal=a work=b,c all=3
label=ds-sr:업무/개인 group=ds-segment
전체=false,업무=true,개인=false
saved=personal renders=1
add personal: 할 일을 추가했습니다. 보이도록 업무/개인 필터를 [전체]로 바꿨습니다. saved=[]
add work: 할 일을 추가했습니다. saved=[work]
add all: 할 일을 추가했습니다. saved=[]" "$AP_OUT" "the personal filter saves the pick, falls back to all when no personal to-do is left and after adding under personal"
  pass "agenda personal filter pick, match and fallback"
fi

# 디자인: 칩·버튼은 토큰만 쓴다(색 리터럴 없음) — 새 규칙 줄에 # 색 값이 없다.
AP_CSS="$(grep -n 'b-agtask__tag\|b-agtask__personal' "$AP_TPLF" | grep -v 'function\|const\|el(' || true)"
[ -n "$AP_CSS" ] || fail "the personal chip and button have style rules"
case "$AP_CSS" in *"#"[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]*) fail "the personal styles use tokens only" ;; esac
pass "agenda personal styles use tokens"

# AC11: 문서 — 보드 스킬·agenda.py 머리·CHANGELOG 조각.
AP_SKILL="$(<"$ROOT/skills/board/SKILL.md")"
for AP_W in "personal" "POST /agenda/personal" "personal.json" "hb-ag-personal"; do
  assert_contains "$AP_SKILL" "$AP_W" "the board skill documents $AP_W"
done
assert_contains "$(sed -n '1,60p' "$ROOT/scripts/board/agenda.py")" "personal?" "the agenda.py header lists personal in the item format"
assert_contains "$(sed -n '1,60p' "$ROOT/scripts/board/agenda.py")" "personal.json" "the agenda.py header lists personal.json"
assert_contains "$(sed -n '1,80p' "$ROOT/scripts/board/board-server.py")" "/agenda/personal" "the server header lists the personal API"
assert_contains "$(cat "$ROOT"/changelog.d/734-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#734)" "the changelog mentions the issue"
pass "agenda personal is documented"

finish_tests
