#!/usr/bin/env bash
# 회귀 테스트 — 보드 '내 일정' 항목 첨부 이미지(images, #691): 어댑터 JSONL의 data URI 정규화(허용 형식·base64·장당 200KB·3장),
# 완료함·아침 요약 재료에서 빠짐, 제목 펼침의 썸네일과 크게 보기 대화상자(가짜 DOM), 안내 문서.
# 실행: bash tests/run.sh board-agenda-images
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AI_T="$TEST_TMP/board-agenda-images"
AI_DATA="$AI_T/data"
AI_TPLF="$ROOT/scripts/board/template.html"
mkdir -p "$AI_T/bin" "$AI_DATA" "$HM_CLAUDE_SKILLS_DIR" "$HM_CODEX_SKILLS_DIR"
cp -R "$ROOT/tests/fixtures/agenda/skills/pics" "$HM_CLAUDE_SKILLS_DIR/"
# 보드 상태 수집이 실제 claude·orca를 부르지 않게 가짜를 둔다.
cat >"$AI_T/bin/claude" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == agents ]]; then echo '[]'; exit 0; fi
exit 1
EOF
cat >"$AI_T/bin/orca" <<'EOF'
#!/usr/bin/env bash
echo '{"ok":true,"result":{"runs":[],"workers":[]}}'
EOF
chmod +x "$AI_T/bin/claude" "$AI_T/bin/orca"

# 경계값 어댑터: 크기 초과 페이로드는 셸 인자가 아니라 python이 만들어 낸다.
mkdir -p "$HM_CLAUDE_SKILLS_DIR/edge"
jq -n '{id: "edge", name: "Example 경계", fetch: ["python3", "-I", "fetch.py"]}' >"$HM_CLAUDE_SKILLS_DIR/edge/agenda.json"
cat >"$HM_CLAUDE_SKILLS_DIR/edge/fetch.py" <<'EOF'
import base64, json
def uri(kind, n, fill=b"\x01"):
    return "data:image/%s;base64,%s" % (kind, base64.b64encode(fill * n).decode())
png = [uri("png", 8 + i, bytes([i + 1])) for i in range(4)]
rows = [
    {"id": "e1", "kind": "todo", "title": "세 형식", "images": [uri("jpeg", 9), uri("png", 10), uri("webp", 11)]},
    {"id": "e2", "kind": "todo", "title": "거부 스킴", "images": [
        uri("svg+xml", 12), uri("gif", 12), "http://example.com/a.png", "javascript:alert(1)", 42, png[0]]},
    {"id": "e3", "kind": "reply", "title": "base64 오류", "images": [
        "data:image/png;base64,@@@", "data:image/png;base64,AAA", "data:image/png;base64,AAAA\n", png[1]]},
    {"id": "e4", "kind": "todo", "title": "네 장", "images": png},
    {"id": "e5", "kind": "todo", "title": "크기", "images": [uri("png", 204801), uri("jpeg", 204800)]},
    {"id": "e6", "kind": "todo", "title": "모두 무효", "images": ["data:image/gif;base64,AAAA", None, {"src": png[0]}]},
    {"id": "e7", "kind": "todo", "title": "배열 아님", "images": png[0]},
]
for r in rows:
    print(json.dumps(r))
EOF

AI_PORT="$(free_port)"
ai_board() {
  env -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN JIRA_BASE_URL= \
    PATH="$AI_T/bin:$PATH" HARNESS_METRICS_DIR="$AI_DATA" HARNESS_CLAUDE_PROJECTS_DIR="$AI_T/projects" \
    HARNESS_CLAUDE_SETTINGS="$AI_T/settings.json" BOARD_PORT="$AI_PORT" BOARD_NO_BROWSER=1 BOARD_IDLE_EXIT=0 \
    BOARD_AGENDA_FETCH_TIMEOUT=10 bash "$ROOT/scripts/board/board.sh" "$@"
}
AI_OPEN="$(ai_board open)"
AI_URL="$(jq -r '.url' <<<"$AI_OPEN")"
AI_TOKEN="${AI_URL#*t=}"
AI_BASE="http://127.0.0.1:$AI_PORT"
track_test_process "$(jq -r '.pid' "$AI_DATA/board/server.json")"
ai_get() { curl -s "$AI_BASE/agenda?t=$AI_TOKEN"; }
ai_post() { curl -s -X POST -H "Origin: $AI_BASE" -d "$(jq -cn --arg t "$AI_TOKEN" --argjson b "$2" '$b + {t: $t}')" "$AI_BASE/agenda/$1"; }
ai_wait() {
  local out=""
  for _ in $(seq 1 75); do
    out="$(ai_get)"
    if jq -e "$1" >/dev/null 2>&1 <<<"$out"; then printf '%s' "$out"; return 0; fi
    sleep 0.2
  done
  printf '%s' "$out"
  return 1
}
ai_item() { jq -c --arg i "$2" '[.items.todo[], .items.reply[]] | map(select(.source != "todo" and .id == $i)) | .[0]' <<<"$1"; }

ai_post connect '{"source":"edge"}' >/dev/null
ai_post connect '{"source":"pics"}' >/dev/null
AI_OUT="$(ai_wait '([.items.todo[], .items.reply[]] | map(select(.source == "edge" or .source == "pics")) | length) == 10')" \
  || fail "edge and pics sources connect and fetch: $(head -c 400 <<<"$AI_OUT")"

# AC1: jpeg·png·webp를 순서대로 남긴다.
AI_E1="$(ai_item "$AI_OUT" e1)"
assert_eq "3|jpeg,png,webp" "$(jq -r '"\(.images | length)|\(.images | map(capture("^data:image/(?<k>[a-z]+);").k) | join(","))"' <<<"$AI_E1")" \
  "jpeg, png and webp data URIs are kept in order"
# AC2: svg·gif·http·javascript:·숫자는 빠지고 같은 항목의 png만 남는다.
AI_PNG0="$(python3 -I -c 'import base64; print("data:image/png;base64," + base64.b64encode(bytes([1]) * 8).decode())')"
assert_eq "1|$AI_PNG0" "$(ai_item "$AI_OUT" e2 | jq -r '"\(.images | length)|\(.images[0])"')" "other schemes, svg, gif and non-strings are dropped"
# AC3: base64 형식 오류(@@@·잘린 패딩·끝 줄바꿈)는 버린다.
assert_eq "1" "$(ai_item "$AI_OUT" e3 | jq -r '.images | length')" "malformed base64 values are dropped"
# AC4: 유효한 4장 → 앞의 3장.
AI_E4="$(ai_item "$AI_OUT" e4)"
AI_PNGS="$(python3 -I -c 'import base64; print(",".join("data:image/png;base64," + base64.b64encode(bytes([i + 1]) * (8 + i)).decode() for i in range(3)))')"
assert_eq "$AI_PNGS" "$(jq -r '.images | join(",")' <<<"$AI_E4")" "only the first three valid images are kept"
# AC5: 204801바이트는 버리고 204800바이트는 남긴다.
assert_eq "1|image/jpeg|204800" "$(ai_item "$AI_OUT" e5 | jq -r '.images[0] as $u | "\(.images | length)|\($u[5:15])|\($u | split(",")[1] | @base64d | length)"')" \
  "an image over 200KB is dropped and one at the limit is kept"
# AC6: 모두 무효이거나 배열이 아니면 images 키가 없고 항목은 남는다.
assert_eq "e6|모두 무효|false" "$(ai_item "$AI_OUT" e6 | jq -r '"\(.id)|\(.title)|\(has("images"))"')" "an item with no valid image has no images key"
assert_eq "e7|배열 아님|false" "$(ai_item "$AI_OUT" e7 | jq -r '"\(.id)|\(.title)|\(has("images"))"')" "a non-array images field is ignored"
# 픽스처 pics: detail과 2장, 이미지만 1장, svg가 섞인 답할 것 → 3장.
assert_eq "2|true 1|false 3|false" "$(jq -r '[("p1", "p2", "p3") as $i | [.items.todo[], .items.reply[]][] | select(.source == "pics" and .id == $i) | "\(.images | length)|\(has("detail"))"] | join(" ")' <<<"$AI_OUT")" \
  "the pics fixture yields 2, 1 and 3 images"
pass "agenda keeps only valid jpeg/png/webp data URIs, up to three of 200KB each"

# AC8: 아침 요약 재료에는 images가 없다.
AI_SUM="$(ai_board agenda summary)"
assert_eq "true" "$(jq -r '.ok' <<<"$AI_SUM")" "agenda summary prints JSON"
assert_eq "true" "$(jq -r '[.replies[], .todos[]] | map(select(.source == "edge" or .source == "pics")) | length > 0' <<<"$AI_SUM")" "summary includes the items that carry images"
assert_eq "0" "$(jq '[.. | objects | select(has("images"))] | length' <<<"$AI_SUM")" "summary has no images key"
case "$AI_SUM" in *data:image*) fail "summary carries no data:image string" ;; esac
# AC7: 이미지가 있는 항목을 완료해도 completed.json에 images가 없다.
assert_eq "true" "$(ai_post "done" '{"source":"pics","id":"p1"}' | jq -r '.ok')" "an item with images can be finished"
AI_DONE="$AI_DATA/board/agenda/completed.json"
assert_eq "p1|false" "$(jq -r '.items[] | select(.source == "pics") | "\(.id)|\(has("images"))"' "$AI_DONE")" "the completed row keeps no images"
grep -q 'data:image' "$AI_DONE" && fail "completed.json carries no data:image string"
pass "images stay out of the completed list and the summary"

ai_board stop >/dev/null

# 화면: agTitle·썸네일·크게 보기를 가짜 DOM으로 돌린다.
AI_TROW="$(sed -n '/function taskRow(/,/^  }$/p' "$AI_TPLF")"
assert_contains "$AI_TROW" "it.title, it.detail, it.images, agPersonalBtn(it))" "task rows (replies and to-dos) pass images to the title"
AI_DONEF="$(sed -n '/function completedFold(/,/^  }$/p' "$AI_TPLF")"
case "$AI_DONEF" in *images*) fail "completed rows pass no images" ;; esac
AI_TPL="$(cat "$AI_TPLF")"
assert_contains "$AI_TPL" '<dialog class="b-dialog b-imgdlg" id="imgdlg"' "the viewer is a b-dialog"
assert_contains "$AI_TPL" 'id="imgdlg-close" value="close" aria-label="닫기"' "the viewer close button has a label"
assert_contains "$AI_TPL" ".b-agthumb:focus-visible { outline: 2px solid var(--color-focus);" "thumbnails show the focus outline"
assert_contains "$AI_TPL" "min-width: var(--size-target-min); min-height: var(--size-target-min);" "thumbnails keep the minimum target size"
assert_contains "$AI_TPL" "object-fit: cover;" "thumbnails crop into a fixed box"
AI_MORE="$(grep -o '\.b-agtask__more { [^}]*}' "$AI_TPLF")"
assert_contains "$AI_MORE" "grid-column: 2 / -1;" "the expanded area spans from the title column"
AI_IMGCSS="$(grep -o '\.b-imgdlg__img { [^}]*}' "$AI_TPLF")"
assert_contains "$AI_IMGCSS" "max-width: calc(100vw" "the large image fits the viewport width"
assert_contains "$AI_IMGCSS" "max-height: calc(100vh" "the large image fits the viewport height"
if command -v node >/dev/null 2>&1; then
  AI_JS="$(sed -n '/const AG_IMG_RE = /p;/let agImgFrom = /p;/function agThumbs(/,/^  }$/p;/function agImgOpen(/,/^  }$/p;/function agImgClosed(/,/^  }$/p;/function agTitle(/,/^  }$/p' "$AI_TPLF")"
  AI_WIRE="$(grep "\$('imgdlg').addEventListener" "$AI_TPLF")"
  [ -n "$AI_JS" ] && [ -n "$AI_WIRE" ] || fail "agTitle, thumbnail and viewer helpers are found in the template"
  # shellcheck disable=SC2016  # JS 스텁의 템플릿 리터럴 ${...}은 node가 펼친다
  AI_STUB='class E { constructor(t) { this.tag = t; this.attrs = {}; this.children = []; this.dataset = {}; this.hidden = false; this.textContent = ""; this.className = ""; this.id = ""; this.on = {}; }
    setAttribute(k, v) { this.attrs[k] = String(v); } getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; } removeAttribute(k) { delete this.attrs[k]; if (k === "src") this.src = ""; }
    append(...c) { this.children.push(...c.filter((x) => x != null)); } addEventListener(n, f) { this.on[n] = f; } focus() { focused = this; } }
  let focused = null;
  const el = (t, c, x) => { const e = new E(t); if (c) e.className = c; if (x != null) e.textContent = x; return e; };
  const icon = (n, c) => el("svg", "ds-icon" + (c ? " " + c : ""));
  const all = (n, f, out = []) => { if (n instanceof E) { if (f(n)) out.push(n); n.children.forEach((c) => all(c, f, out)); } return out; };
  let renders = 0; const renderBoard = () => { renders++; };
  const agExp = new Set();
  const dlg = new E("dialog"); dlg.open = false; let shown = 0;
  dlg.showModal = () => { dlg.open = true; shown++; }; dlg.close = () => { dlg.open = false; dlg.on.close(); };
  const ids = { imgdlg: dlg, "imgdlg-img": new E("img"), "imgdlg-close": new E("button") };
  const $ = (id) => ids[id];
  const CSS = { escape: (s) => s }; let live = [];
  const document = { querySelector: (q) => live.find((x) => q === `[data-key="${x.dataset.key}"]`) || null };'
  AI_OUT="$(AI_JS="$AI_STUB
$AI_JS
$AI_WIRE" node -e 'eval(process.env.AI_JS + `
    const P = (n) => "data:image/png;base64," + "AAAA".repeat(n);
    const thumbs = (box) => all(box, (x) => x.className === "b-agthumb");
    const imgs = (box) => all(box, (x) => x.tag === "img");
    // AC9: detail 없이 images만 → 펼침 영역이 생기고 aria-controls가 그 영역을 가리킨다.
    let [b, box] = agTitle("b-agtask__title", "task:s:1", "agtitle:s:1", "제목", "", [P(1), P(2)]);
    console.log(["only-images", box && box.tag, box && box.className, box && box.id === b.getAttribute("aria-controls"), box && box.hidden,
      thumbs(box).length, imgs(box).map((i) => i.alt + "/" + i.getAttribute("loading")).join(";"),
      thumbs(box).map((t) => t.getAttribute("aria-label")).join(";"), all(box, (x) => x.className === "b-agtask__detail").length, b.title].join(" "));
    // detail과 images → detail 문단이 먼저, 그다음 썸네일 줄.
    [b, box] = agTitle("c", "task:s:2", "k", "제목", "본문", [P(1)]);
    console.log(["both", box.className, box.children.map((c) => c.className).join(","), box.children[0].textContent, b.title.replace(/\\n/g, "|")].join(" "));
    // 둘 다 없으면 지금처럼 null, detail만 있으면 지금처럼 p 하나(기존 인자 다섯 개).
    console.log("none " + agTitle("c", "task:s:3", "k", "t")[1] + " " + agTitle("c", "task:s:3", "k", "t", "", [])[1]);
    const d5 = agTitle("c", "task:s:4", "k", "t", "d")[1]; console.log("detail-only " + d5.tag + " " + d5.className + " " + d5.textContent);
    // AC11: svg·외부 URL·숫자는 그리지 않고, 4장 중 3장만 그린다.
    const svg = "data:image/svg+xml;base64,PHN2Zz4=";
    console.log("svg-only " + agTitle("c", "task:s:5", "k", "t", "", [svg, "http://x/a.png", 7])[1]);
    box = agTitle("c", "task:s:6", "k", "t", "", [svg, P(1), P(2), P(3), P(4)])[1];
    console.log("mixed " + imgs(box).length + " " + imgs(box).map((i) => i.src === P(imgs(box).indexOf(i) + 1)).join(",") + " " + imgs(box).every((i) => !i.src.includes("svg")));
    // AC10: 썸네일을 누르면 showModal, 큰 img src·alt가 같고 닫기 버튼에 초점, 닫으면 그 썸네일로 초점.
    box = agTitle("c", "task:s:7", "k", "보고서", "", [P(1), P(2)])[1];
    const t2 = thumbs(box)[1]; t2.onclick();
    console.log(["open", shown, dlg.open, ids["imgdlg-img"].src === P(2), ids["imgdlg-img"].alt, focused === ids["imgdlg-close"]].join(" "));
    t2.onclick(); console.log("reopen-while-open " + shown);
    dlg.close(); console.log("closed " + dlg.open + " " + (focused === t2) + " src=" + (ids["imgdlg-img"].src || ""));
    // 바깥 클릭(e.target === dlg)은 닫고, 안쪽 클릭은 두지 않는다.
    thumbs(box)[0].onclick(); dlg.on.click({ target: ids["imgdlg-img"] }); console.log("inner-click " + dlg.open);
    dlg.on.click({ target: dlg }); console.log("outside-click " + dlg.open + " " + (focused === thumbs(box)[0]));
    // 썸네일마다 고유 data-key — 다시 그려도 keepFocus가 완료 버튼이 아니라 같은 썸네일을 찾는다.
    console.log("keys " + thumbs(box).map((t) => t.dataset.key).join(","));
    // 크게 보기를 연 채로 다시 그려져 연 썸네일이 끊기면, 닫을 때 같은 key의 새 썸네일로 초점을 돌린다.
    const old = thumbs(box)[1]; old.onclick(); old.isConnected = false;
    const fresh = thumbs(agTitle("c", "task:s:7", "k", "보고서", "", [P(1), P(2)])[1]); live = fresh;
    dlg.close(); console.log("rerender-close " + (focused === fresh[1]));
    // 펼침 상태 토글은 지금과 같다.
    [b, box] = agTitle("c", "task:s:8", "k", "t", "", [P(1)]); b.onclick();
    console.log("toggle " + agExp.has("task:s:8") + " " + agTitle("c", "task:s:8", "k", "t", "", [P(1)])[1].hidden);
  `)')"
  assert_eq "only-images div b-agtask__more true true 2 첨부 이미지 1/2: 제목/lazy;첨부 이미지 2/2: 제목/lazy 이미지 1 크게 보기;이미지 2 크게 보기 0 제목
both b-agtask__more b-agtask__detail,b-agthumbs 본문 제목|본문
none null null
detail-only p b-agtask__detail d
svg-only null
mixed 3 true,true,true true
open 1 true true 첨부 이미지 2/2: 보고서 true
reopen-while-open 1
closed false true src=
inner-click true
outside-click false true
keys agthumb:task:s:7:1,agthumb:task:s:7:2
rerender-close true
toggle true false" "$AI_OUT" "thumbnails render under the expanded title and open a modal viewer that returns focus"
fi
pass "agenda titles show image thumbnails and a large view"

# 문서·조각
assert_contains "$(cat "$ROOT/skills/board/SKILL.md")" "images?" "the board skill documents images"
assert_contains "$(cat "$ROOT/scripts/board/agenda.py")" "images?" "the agenda module docstring documents images"
# 릴리스 준비가 조각을 CHANGELOG.md로 옮기므로 둘 중 한 곳에 있으면 된다.
assert_contains "$(cat "$ROOT"/changelog.d/691-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#691)" "changelog entry for #691"
pass "images are documented"

finish_tests
