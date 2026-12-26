#!/usr/bin/env bash
# 회귀 테스트 — bitbucket 카탈로그 스킬: 연결 확인·값 추천·팀 규칙·PR 댓글 스크립트 (#1362)
# 실행: bash tests/run.sh setup-bitbucket
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-setup.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-setup.sh"

SETUP_T="$TEST_TMP/setup-bitbucket"
SETUP_CATALOG="$ROOT/catalog"
mkdir -p "$SETUP_T/data" "$SETUP_T/team/skills"
printf '{}\n' >"$SETUP_T/settings.json"
cat >"$SETUP_T/http.sh" <<'STUB'
#!/usr/bin/env bash
conf="$(cat)"
printf '%s\n' "$*" >>"${0%/*}/argv.log"
case "$conf" in *bad-token*) printf 'HTTP 401\n' >&2; exit 1 ;; esac
case "$1" in
  */repositories/acme\?*role=member*) printf '{"values":[{"slug":"web","mainbranch":{"name":"develop"},"workspace":{"slug":"acme","name":"Acme"}},{"slug":"empty","mainbranch":null,"workspace":{"slug":"acme"}}]}' ;;
  */repositories/noscope\?*) printf 'HTTP 403\n' >&2; exit 1 ;;
  */repositories/hidden\?*) printf '{"values":[]}' ;;
  *) printf 'HTTP 404\n' >&2; exit 1 ;;
esac
STUB
chmod +x "$SETUP_T/http.sh"
SETUP_ENV=(HM_SETUP_HTTP="$SETUP_T/http.sh")
bb_check() { setup_cmd check bitbucket | jq -r "$1"; }

assert_eq "BITBUCKET_WORKSPACE,ATLASSIAN_USER,BITBUCKET_API_TOKEN" "$(bb_check '.missing | join(",")')" "bitbucket check names missing keys"
if setup_cmd set --tool claude BITBUCKET_API_TOKEN tok-in-argv 2>/dev/null; then fail "bitbucket token accepted as an argument"; fi
setup_cmd set --tool claude BITBUCKET_WORKSPACE acme >/dev/null
setup_cmd set --tool claude ATLASSIAN_USER me@acme.test >/dev/null
printf 'good-token\n' | setup_cmd set --tool claude BITBUCKET_API_TOKEN >/dev/null
assert_eq "true Acme" "$(bb_check '"\(.ok) \(.as)"')" "bitbucket check shows the workspace"
if grep -q 'good-token' "$SETUP_T/argv.log"; then fail "bitbucket token leaked into HTTP arguments"; fi
assert_eq "web:develop empty:null" "$(setup_cmd detect bitbucket | jq -r '[.repos[] | "\(.slug):\(.main)"] | join(" ")')" "bitbucket detect lists repositories with the main branch"
setup_cmd set --tool claude BITBUCKET_WORKSPACE hidden >/dev/null
assert_eq "false no repositories" "$(bb_check '"\(.ok) \(.error)"')" "an empty 200 list is not a working connection"
setup_cmd set --tool claude BITBUCKET_WORKSPACE noscope >/dev/null
assert_contains "$(bb_check .hint)" "read:repository:bitbucket" "bitbucket 403 names the scopes"
setup_cmd set --tool claude BITBUCKET_WORKSPACE nope >/dev/null
assert_contains "$(bb_check .hint)" "BITBUCKET_WORKSPACE" "bitbucket 404 points at the workspace"
setup_cmd set --tool claude BITBUCKET_WORKSPACE acme >/dev/null
printf 'bad-token\n' | setup_cmd set --tool claude BITBUCKET_API_TOKEN >/dev/null
assert_contains "$(bb_check '"\(.error) \(.hint)"')" "HTTP 401 Bitbucket용" "bitbucket 401 points at the scoped token"

# 팀 규칙: 카탈로그에 있으므로 팀 원본의 skills/bitbucket.md를 받고, 개인 내용은 남긴다.
printf -- '- 댓글은 두 문장까지\n' >"$SETUP_T/team/skills/bitbucket.md"
mkdir -p "$SETUP_T/data/skills"
printf -- '- 내 규칙\n' >"$SETUP_T/data/skills/bitbucket.md"
SETUP_ENV=(HM_TEAM_RULES="$SETUP_T/team")
BB_SHA="$(setup_cmd team list | jq -r '.skills[]? | select(.name == "bitbucket") | .sha256')"
[[ -n "$BB_SHA" ]] || fail "team list misses bitbucket"
setup_cmd team apply bitbucket --sha "$BB_SHA" >/dev/null
assert_contains "$(cat "$SETUP_T/data/skills/bitbucket.md")" "댓글은 두 문장까지" "team rules reach the bitbucket profile"
assert_contains "$(cat "$SETUP_T/data/skills/bitbucket.md")" "- 내 규칙" "personal bitbucket rules are kept"
pass "setup bitbucket: connection check, repository detection, team rules (#1362)"

python3 -I -B - "$ROOT/catalog/bitbucket/scripts/comment.py" <<'PY' || fail "bitbucket comment.py"
import base64, contextlib, http.client, importlib.util, io, json, os, sys, urllib.error
from unittest import mock

spec = importlib.util.spec_from_file_location("comment", sys.argv[1])
c = importlib.util.module_from_spec(spec)
spec.loader.exec_module(c)
ENV = {"BITBUCKET_WORKSPACE": "acme", "ATLASSIAN_USER": "me@acme.test", "BITBUCKET_API_TOKEN": "tok-secret"}


def run(*args, body="부탁드립니다.\n- 하나\n- 둘", env=ENV, reply=b'{"links":{"html":{"href":"https://example.com/1"}}}', err=None):
    out = io.StringIO()
    with mock.patch.object(sys, "argv", ["comment.py", *args]), mock.patch.object(sys, "stdin", io.StringIO(body)), \
            mock.patch.dict(os.environ, env, clear=True), contextlib.redirect_stdout(out), contextlib.redirect_stderr(out), \
            mock.patch.object(c.OPENER, "open", side_effect=err, return_value=io.BytesIO(reply)) as sent:
        try:
            rc = c.main()
        except SystemExit as e:
            rc = e.code
    assert "tok-secret" not in out.getvalue(), "토큰이 출력에 나왔다"
    return rc, sent, out.getvalue()


def eq(want, got):
    assert want == got, f"{want!r} != {got!r}"


# 형식: 목록 앞뒤 빈 줄, 줄바꿈 유지, 코드 블록은 그대로
eq("부탁\n\n- 하나\n- 둘\n\n감사합니다", c.markdown("부탁\n- 하나\n- 둘\n감사합니다"))
eq("첫 줄  \n둘째 줄", c.markdown("첫 줄\n둘째 줄"))
eq("보기\n\n```\na\n- b\n```\n\n끝", c.markdown("보기\n```\na\n- b\n```\n끝"))
eq("```npm test``` 실행\n\n- 가\n- 나", c.markdown("```npm test``` 실행\n- 가\n- 나"))
eq("~~~\na\n- b\nc\n~~~\n\n끝", c.markdown("~~~\na\n- b\nc\n~~~\n끝"))
eq("````\na\n```\n- b\n````\n\n끝\n\n- z", c.markdown("````\na\n```\n- b\n````\n끝\n- z"))
eq("가\n\n1. 나", c.markdown("가\r\n\r\n1. 나"))

rc, sent, out = run("web", "7")
req = sent.call_args[0][0]
eq((0, 1, "POST", "https://api.bitbucket.org/2.0/repositories/acme/web/pullrequests/7/comments"), (rc, sent.call_count, req.method, req.full_url))
eq({"content": {"raw": "부탁드립니다.\n\n- 하나\n- 둘"}}, json.loads(req.data))
assert "https://example.com/1" in out
eq("Basic " + base64.b64encode(b"me@acme.test:tok-secret").decode(), req.get_header("Authorization"))
assert sent.call_args.kwargs["timeout"] > 0
# redirect를 따라가면 인증 헤더가 다른 주소로 간다
handler = [h for h in c.OPENER.handlers if isinstance(h, c.urllib.request.HTTPRedirectHandler)]
eq([c.NoRedirect], [type(h) for h in handler])
eq(None, handler[0].redirect_request(req, None, 302, "x", {}, "https://example.com/"))
_, sent, _ = run("web", "7", "--path", "a.py", "--line", "3")
eq({"path": "a.py", "to": 3}, json.loads(sent.call_args[0][0].data)["inline"])

rc, sent, out = run("web", "7", "--dry-run", env={})
eq((0, 0), (rc, sent.call_count))
for args, kw in ((("../x", "7"), {}), (("web", "0"), {}), (("web", "7", "--path", "a"), {}), (("web", "7", "--line", "3"), {}), (("web", "7"), {"body": " "})):
    rc, sent, _ = run(*args, **kw)
    eq((2, 0), (rc, sent.call_count))
for env in ({**ENV, "BITBUCKET_API_TOKEN": ""}, {**ENV, "BITBUCKET_WORKSPACE": "acme/../x"}):
    rc, sent, _ = run("web", "7", env=env)
    eq((1, 0), (rc, sent.call_count))

# 거절은 1, 올라갔는지 모르면 3. 어느 쪽도 다시 보내지 않는다.
http_error = lambda code: urllib.error.HTTPError("u", code, "x", {}, io.BytesIO(b"denied"))
for want, kw in ((1, {"err": http_error(403)}), (1, {"err": http_error(302)}), (3, {"err": http_error(502)}), (3, {"err": TimeoutError()}),
                 (3, {"err": http.client.RemoteDisconnected()}), (3, {"reply": b"<html>"}), (0, {"reply": b"{}"})):
    rc, sent, _ = run("web", "7", **kw)
    eq((want, 1), (rc, sent.call_count))
PY
# SKILL.md의 bb 함수: 문서 그대로 bash와 zsh에서 돈다(zsh의 path는 PATH에 묶여 있다). 자격 증명은 인자가 아니라 stdin으로만 간다.
BB_BIN="$SETUP_T/bin"
mkdir -p "$BB_BIN"
cat >"$BB_BIN/curl" <<'STUB'
#!/usr/bin/env bash
printf 'args=%s|stdin=%s' "$*" "$(cat)"
STUB
chmod +x "$BB_BIN/curl"
awk '/^```bash$/ {on = 1; next} /^```$/ {if (on) exit} on' "$ROOT/catalog/bitbucket/SKILL.md" >"$SETUP_T/bb.sh"
printf '\nbb GET "/web/pullrequests/7" -L\n' >>"$SETUP_T/bb.sh"
for sh in bash zsh; do
  command -v "$sh" >/dev/null || continue
  assert_eq 'args=-sS --fail-with-body -K - -X GET https://api.bitbucket.org/2.0/repositories/acme/web/pullrequests/7 -L|stdin=user = "me@acme.test:tok"' \
    "$(PATH="$BB_BIN:$PATH" BITBUCKET_WORKSPACE=acme ATLASSIAN_USER=me@acme.test BITBUCKET_API_TOKEN=tok "$sh" "$SETUP_T/bb.sh")" "SKILL.md bb() works in $sh"
done
pass "bitbucket comment.py: keeps lists and line breaks, sends once, separates rejected from unknown (#1362)"
finish_tests
