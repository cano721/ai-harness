#!/usr/bin/env python3
"""Bitbucket Cloud PR 댓글 하나를 올린다. 본문은 표준 입력으로 받는다.

    python3 -I comment.py <저장소 slug> <PR 번호> [--path 파일 --line 줄] [--dry-run] <<'EOT'
    본문
    EOT

Bitbucket은 목록 앞에 빈 줄이 없거나 줄만 바꾸면 한 문단으로 붙여 보여 준다. 그래서 올리기 전에 형식을 맞춘다.
응답을 못 받으면 올라갔는지 알 수 없으므로 저절로 다시 보내지 않는다.
종료 코드: 0 올림(또는 --dry-run) · 1 올리지 못함 · 2 인자 오류 · 3 올라갔는지 모름
"""
import argparse
import base64
import http.client
import json
import os
import re
import sys
import urllib.error
import urllib.request

API = "https://api.bitbucket.org/2.0/repositories"
SLUG = re.compile(r"[\w-][\w.-]*", re.A)
ITEM = re.compile(r"\s*(?:[-*]|(\d+)[.)])\s+(.+)")
FENCE = re.compile(r"\s*(`{3,}|~{3,})(.*)")  # 코드 블록 울타리. 한 줄 안에서 닫히는 ```코드```는 울타리가 아니다


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """인증 헤더가 다른 주소로 따라가지 않게 redirect를 오류로 둔다."""

    def redirect_request(self, *_):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def markdown(text):
    """입력한 줄바꿈이 그대로 보이는 Markdown으로 바꾼다. 코드 블록 안은 건드리지 않는다."""
    out, code, closed = [], "", False  # code: 열린 코드 블록의 울타리, closed: 바로 앞 줄이 닫는 울타리
    for ln in text.strip().replace("\r\n", "\n").split("\n"):
        m = FENCE.fullmatch(ln)
        if code:
            closed = bool(m and m[1][0] == code[0] and len(m[1]) >= len(code) and not m[2].strip())
            code = "" if closed else code
            out.append(ln)
            continue
        code = m[1] if m and not (m[1][0] == "`" and "`" in m[2]) else ""
        if out and out[-1].strip() and ln.strip():
            if code or closed or bool(ITEM.fullmatch(ln)) != bool(ITEM.fullmatch(out[-1])):
                out.append("")
            elif not ITEM.fullmatch(ln):
                out[-1] = out[-1].rstrip() + "  "
        closed = False
        out.append(ln)
    return "\n".join(out)


def main():
    p = argparse.ArgumentParser(description="Bitbucket Cloud PR 댓글을 올린다(본문은 표준 입력)")
    p.add_argument("repo", help="저장소 slug")
    p.add_argument("pr", type=int, help="PR 번호")
    p.add_argument("--path", help="줄 댓글을 달 파일")
    p.add_argument("--line", type=int, help="줄 댓글을 달 새 파일의 줄 번호")
    p.add_argument("--dry-run", action="store_true", help="올리지 않고 올릴 글만 보여 준다")
    a = p.parse_args()
    if not SLUG.fullmatch(a.repo):
        p.error("저장소는 slug만 받는다")
    if a.pr < 1 or (a.line is not None and a.line < 1):
        p.error("PR 번호와 줄 번호는 1 이상이다")
    if (a.path is None) != (a.line is None) or a.path == "":
        p.error("--path와 --line은 함께 쓴다")
    body = markdown(sys.stdin.read())
    if not body:
        p.error("본문이 비어 있다")
    if a.dry_run:
        print(body)
        return 0
    env = {k: os.environ.get(k, "") for k in ("BITBUCKET_WORKSPACE", "ATLASSIAN_USER", "BITBUCKET_API_TOKEN")}
    missing = [k for k, v in env.items() if not v]
    if missing:
        print(f"환경변수가 없다: {', '.join(missing)}", file=sys.stderr)
        return 1
    if not SLUG.fullmatch(env["BITBUCKET_WORKSPACE"]):
        print("BITBUCKET_WORKSPACE는 워크스페이스 slug만 받는다", file=sys.stderr)
        return 1
    data = {"content": {"raw": body}}
    if a.path:
        data["inline"] = {"path": a.path, "to": a.line}
    auth = base64.b64encode(f"{env['ATLASSIAN_USER']}:{env['BITBUCKET_API_TOKEN']}".encode()).decode()
    req = urllib.request.Request(
        f"{API}/{env['BITBUCKET_WORKSPACE']}/{a.repo}/pullrequests/{a.pr}/comments", json.dumps(data).encode(),
        method="POST", headers={"Content-Type": "application/json", "Authorization": f"Basic {auth}"})
    unknown = "올라갔을 수 있으니 PR을 확인하기 전에는 다시 올리지 않는다"
    try:
        with OPENER.open(req, timeout=30) as r:
            got = json.load(r)
    except urllib.error.HTTPError as e:
        if e.code >= 500:
            print(f"서버 오류 HTTP {e.code}. {unknown}", file=sys.stderr)
            return 3
        print(f"올리지 못했다: HTTP {e.code} {e.read(500).decode(errors='replace')}", file=sys.stderr)
        return 1
    except (OSError, ValueError, http.client.HTTPException) as e:
        print(f"응답을 받지 못했다({type(e).__name__}). {unknown}", file=sys.stderr)
        return 3
    link = got
    for key in ("links", "html", "href"):
        link = link.get(key) if isinstance(link, dict) else None
    print(f"올림: {link or '주소를 받지 못했다'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
