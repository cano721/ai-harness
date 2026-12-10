#!/usr/bin/env python3
"""UX 라이팅 규칙 문서(.ai-harness/docs/ux-writing.md)로 화면 문구를 결정적으로 검사한다.

스크립트는 기계가 틀리지 않는 것만 본다: 용어집·금지 표현의 문자열 일치와, 문서가 정한 종결 어미
(해요체/합니다체)와 다른 문장. 포매터가 여러 줄로 나눈 JSX 텍스트는 하나의 문구로 묶어 시작 줄로 보고한다.
버튼이 동작을 드러내는지, 사용자 관점인지 같은 맥락 판단은
ux-writing-audit 스킬의 LLM 검토 몫이다(#293). 같은 입력이면 같은 결과를 낸다.

  check   --text TEXT [--text TEXT ...] | --file PATH | --diff [BASE] | --diff-file PATH   위반 표 출력
  extract [PATH...]                                                      기존 문구 실측(빌더용)

규칙 문서 위치(check, #445): --doc을 주면 그 경로만 쓴다. 없으면 manifest(.ai-harness/harness.json)의
ux_writing.rules를 harness-manifest.sh ux-writing으로 읽고(검증·경고 규칙의 단일 출처), 그 키가 없으면(manifest가 없거나
JSON이 아니어도) 기본 경로 .ai-harness/docs/ux-writing.md다.
  - 저장소 상대 경로: <root>/<경로>.
  - product_repo:<경로>: 기획 저장소에서 코드 저장소와 같은 이름의 브랜치(origin 먼저), 없으면 코드 저장소 기준 브랜치
    (upstream 추적 설정, 없으면 러너 fork_scan과 같은 갈라진 통합·release·hotfix 브랜치)와 같은 이름의 브랜치(#1009),
    그것도 없으면 기본 브랜치(origin/HEAD, 없으면 HEAD)를 git show로 읽기만 한다. 읽은 ref는 표시 경로
    product_repo:<경로> @ <ref>로 출력에 남는다. 기획 저장소 위치는 harness-manifest.sh product-repo의 path 줄(링크된 worktree면 메인 worktree 기준, #955)이다.
    기획 저장소가 이 PC에 없으면 로컬 기본 경로로 대체하고, 그 ref에 문서가 없으면 미채점이다.
    로컬 기본 경로에 복사본도 있으면 공통 절(말투·원칙·용어집·금지 표현 절 전체와 문체 절의 종결 어미: 줄)이 다를 때 stderr에 경고한다 — 판정은 정본 기준.

종료 코드: 0 위반 없음, 1 위반 있음, 2 잘못된 인자 또는 manifest 위반, 3 규칙 문서 없음(미채점).
"""
import argparse
import fnmatch
import json
import os
import re
import subprocess
import sys

DEFAULT_DOC = ".ai-harness/docs/ux-writing.md"
SCRIPTS_DIR = os.path.dirname(os.path.abspath(__file__))
# 문체 절에서 린터가 읽는 종결 어미 줄
STYLE_LINE = re.compile(r"^\s*[-*]\s*(종결\s*어미|sentence\s*ending)\s*:\s*([^<\s]+)", re.I)
# 정본과 로컬 복사본의 드리프트를 비교하는 공통 절: (section_key로 정규화한 이름, 비교할 줄 필터 — None이면 절 전체)
COMMON_SECTIONS = (("말투", None), ("문체", STYLE_LINE), ("원칙", None), ("용어집", None), ("금지 표현", None))
HANGUL = re.compile(r"[가-힣]")
LETTER = re.compile(r"[A-Za-z가-힣]")
QUOTED = re.compile(r"\"((?:[^\"\\]|\\.)*)\"|'((?:[^'\\]|\\.)*)'|`([^`]*)`")
JSX_TEXT = re.compile(r">([^<>{}]*[A-Za-z가-힣][^<>{}]*)<")
SENTENCE_SPLIT = re.compile(r"(?<=[.!?。])\s+|\n")
TRAILING = re.compile(r"[\s.!?…~:;,)\]\"'”’>]+$")
FORMAL_END = re.compile(r"(니다|니까)$")
POLITE_END = re.compile(r"(요|죠)$")
# '요'로 끝나지만 종결 어미가 아닌 명사
NOT_ENDING_YO = {"필요", "중요", "주요", "개요", "수요", "소요", "강요", "요요", "불필요", "기요"}
STYLE_ALIASES = {
    "해요체": "polite", "polite": "polite",
    "합니다체": "formal", "formal": "formal",
}
TEXT_EXTS = {"", ".md", ".txt", ".markdown"}
HASH_COMMENT_EXTS = {".py", ".sh", ".rb", ".yml", ".yaml", ".toml", ".properties", ".conf"}
UI_EXTS = {
    ".tsx", ".jsx", ".ts", ".js", ".vue", ".svelte", ".html", ".htm", ".json", ".yml", ".yaml",
    ".properties", ".strings", ".xml", ".kt", ".java", ".swift", ".dart", ".erb", ".jinja",
    ".j2", ".hbs", ".php", ".jsp", ".ftl", ".mustache", ".arb", ".po",
}
# 태그 사이에 텍스트를 두는 마크업. .ts는 JSX가 없고 제네릭 <>만 오탐한다.
JSX_MULTILINE_EXTS = {".tsx", ".jsx", ".js", ".vue", ".svelte", ".html", ".htm"}
JSX_EXPR_COMMENT = re.compile(r"\{\s*/\*.*?\*/\s*\}")
JSX_EXPR = re.compile(r"\{[^{}]*\}")
JSX_PLACEHOLDER = "\x00"
SKIP_DIRS = ("node_modules/", "dist/", "build/", ".next/", "vendor/", "coverage/", ".git/")
SKIP_PARTS = ("test", "spec", "__tests__", "fixture", "mock", "stories")


def section_key(title):
    title = re.sub(r"\(.*?\)", "", title).strip().lower()
    return title


def split_sections(text):
    """## 절 이름(section_key) → 절 본문 줄 목록."""
    sections = {}
    current = None
    for line in text.split("\n"):
        m = re.match(r"^##\s+(.+?)\s*$", line)
        if m and not line.startswith("###"):
            current = section_key(m.group(1))
            sections.setdefault(current, [])
            continue
        if current is not None:
            sections[current].append(line)
    return sections


def parse_doc(path):
    with open(path, encoding="utf-8") as fh:
        return parse_doc_text(fh.read())


def parse_doc_text(text):
    """규칙 문서에서 기계가 읽는 항목만 뽑는다: 금지어 → 표준어, 종결 어미."""
    sections = split_sections(text)

    def pick(*names):
        for name in names:
            if name in sections:
                return sections[name]
        return []

    terms = []
    rows = [l for l in pick("용어집", "glossary") if l.strip().startswith("|")]
    if rows:
        header = [c.strip().lower() for c in rows[0].strip().strip("|").split("|")]
        pref_i = next((i for i, c in enumerate(header) if c in ("표준어", "preferred")), None)
        forb_i = next((i for i, c in enumerate(header) if c in ("금지어", "forbidden")), None)
        if pref_i is not None and forb_i is not None:
            for row in rows[1:]:
                cells = [c.strip() for c in row.strip().strip("|").split("|")]
                if len(cells) <= max(pref_i, forb_i) or set(cells[0]) <= set("-: "):
                    continue
                for bad in re.split(r"[,、·/]", cells[forb_i]):
                    bad = bad.strip().strip("`")
                    if bad:
                        terms.append((bad, cells[pref_i].strip("`"), "용어집"))
    for line in pick("금지 표현", "금지어", "prohibited terms", "prohibited"):
        m = re.match(r"^\s*[-*]\s+(.+?)\s*$", line)
        if not m or m.group(1).startswith("<!--"):
            continue
        parts = re.split(r"\s*(?:→|->)\s*", m.group(1), maxsplit=1)
        bad = parts[0].strip().strip("`")
        if bad:
            terms.append((bad, parts[1].strip().strip("`") if len(parts) > 1 else "", "금지 표현"))

    def paths(*names):
        found = []
        for line in pick(*names):
            m = re.match(r"^\s*[-*]\s+`?([^`\s]+)`?", line)
            if m:
                found.append(m.group(1).lstrip("/"))
        return found

    excludes = paths("검사 제외 경로", "제외 경로", "excluded paths", "exclude paths")
    # 선택 절(#1005): 있으면 diff·untracked 중 이 경로만 본다(확장자·기본 제외 규칙에 더해 좁힌다). 제외 경로가 우선한다.
    targets = paths("검사 대상 경로", "대상 경로", "target paths", "included paths")

    style = None
    for line in pick("문체", "language and style", "style"):
        m = STYLE_LINE.match(line)
        if m:
            style = STYLE_ALIASES.get(m.group(2).strip().lower())
    return {"terms": terms, "style": style, "excludes": excludes, "targets": targets}


# 개발자만 보는 문자열: 로그·예외·단언. 사용자 화면 문구가 아니다.
# toast.warn("…")처럼 사용자에게 보이는 호출은 남도록 console·logger 뒤의 호출만 맞춘다.
DEV_ONLY = re.compile(r"\b(console|logger|log)\.\w+\s*\(|\bthrow\b|\bassert\w*\s*\(|\bnew\s+\w*Error\s*\(")
# 상수·클래스 이름(FOO_BAR, FooBar_Baz)이 들어간 조각은 개발자 설명이다.
IDENTIFIER = re.compile(r"\b[A-Z][A-Z0-9]+_[A-Z0-9_]+\b|\b[a-z]+[A-Z]\w*\s*[:=(]")


def is_comment(stripped, ext):
    if stripped.startswith(("//", "/*", "*", "<!--", "{/*")):
        return True
    if ext == ".properties" and stripped.startswith("!"):
        return True
    return stripped.startswith("#") and ext in HASH_COMMENT_EXTS


def segments(line, ext):
    """한 줄에서 사람이 읽는 문구 조각만 꺼낸다. 식별자·경로·키는 버린다."""
    stripped = line.strip()
    if not stripped or is_comment(stripped, ext):
        return []
    throw_message = re.search(r"\bthrow\b", stripped) and (
        HANGUL.search(stripped)
        or any(
            " " in next(g for g in m.groups() if g is not None)
            or re.fullmatch(r"[A-Za-z]+", next(g for g in m.groups() if g is not None))
            for m in QUOTED.finditer(stripped)
        )
    )
    if ext not in TEXT_EXTS and DEV_ONLY.search(stripped) and not (
        throw_message
    ):
        return []
    if ext == ".properties":
        sep = re.search(r"(?<!\\)[=:]", line)
        value = line[sep.end():] if sep else ""
        if value:
            decoded = re.sub(r"\\u([0-9a-fA-F]{4})", lambda m: chr(int(m.group(1), 16)), value)
            return [decoded.strip()] if LETTER.search(decoded) else []
    if ext in TEXT_EXTS or ext == ".textblock":
        return [stripped]
    found = [stripped] if ext == ".jsxtext" else []
    if ext in (".java", ".kt"):
        found.extend(re.findall(r'"""(.*?)"""', line))
    if ext != ".jsxtext":
        for m in QUOTED.finditer(line):
            found.append(next(g for g in m.groups() if g is not None))
        found.extend(m.group(1) for m in JSX_TEXT.finditer(line))
    out = []
    for seg in found:
        seg = seg.strip()
        if not LETTER.search(seg):
            continue
        if not HANGUL.search(seg) and " " not in seg and not throw_message:
            continue  # 영문 한 단어는 키·클래스명·경로일 가능성이 높다
        if IDENTIFIER.search(seg):
            continue
        out.append(seg)
    return out


# JSX 여는 태그. 식별자 바로 뒤의 '<'(useState<string>)는 제네릭이고, '/>'는 자기 닫힘이다.
JSX_OPEN_TAG = re.compile(r"(?<![\w$.])<[A-Za-z][\w.:-]*(?:\s[^<>]*)?(?<![/=-])>")
JSX_RUN_END = re.compile(r"[^<>]*<(?:/|[A-Za-z])")


def jsx_run_start(line):
    """줄이 JSX 여는 태그(와 그 뒤 텍스트)로 끝나면 텍스트 시작 위치, 아니면 -1."""
    last = None
    for m in JSX_OPEN_TAG.finditer(line):
        last = m
    if last is None or "<" in line[last.end():] or ">" in line[last.end():]:
        return -1
    return last.end()


def jsx_expr_mask(text, depth):
    """{표현식} 안의 글자만 남기고 나머지는 공백으로 바꾼다. (가린 줄, 끝 깊이)를 낸다."""
    out = []
    for ch in text:
        if ch == "{":
            depth += 1
        out.append(ch if depth > 0 else " ")
        if ch == "}" and depth > 0:
            depth -= 1
    return "".join(out), depth


def jsx_text_runs(lines, ext):
    """포매터가 여러 줄로 나눈 태그 사이 텍스트를 (시작 줄, 끝 줄, 문구, 중간 줄 표현식)으로 낸다.

    시작 줄은 JSX 여는 태그(<Tag ...>)로 끝나거나 그 뒤에 텍스트만 있고, 중간 줄에는 '<'·'>'가 없고,
    끝 줄은 '</'나 '<Tag' 앞에 '<'·'>' 없는 텍스트만 둔다.
    {/* */} 주석은 지우고 다른 {표현식}은 {…}로 바꾼다. 짝이 맞지 않는 중괄호가 남거나
    줄 단위 제외 규칙(DEV_ONLY 등)에 걸리면 문구가 아니다 — 그 줄들은 줄 단위 검사로 남는다.
    중간 줄 표현식({줄 번호: 표현식 밖을 공백으로 가린 줄})은 {…}로 감춘 문자열 리터럴을 줄 단위로 검사하는 데 쓴다.
    """
    if ext not in JSX_MULTILINE_EXTS:
        return
    i = 0
    while i < len(lines):
        line = lines[i]
        begin = jsx_run_start(line)
        if begin < 0 or is_comment(line.strip(), ext):
            i += 1
            continue
        k = i + 1
        while k < len(lines) and "<" not in lines[k] and ">" not in lines[k]:
            k += 1
        if k >= len(lines):
            return
        if JSX_RUN_END.match(lines[k]):
            parts = [line[begin:], *lines[i + 1:k], lines[k][:lines[k].find("<")]]
            text = JSX_EXPR_COMMENT.sub(" ", " ".join(p.strip() for p in parts if p.strip()))
            while True:
                replaced = JSX_EXPR.sub(JSX_PLACEHOLDER, text)
                if replaced == text:
                    break
                text = replaced
            text = re.sub(r"\s+", " ", text).strip()
            if text and "{" not in text and "}" not in text:
                text = text.replace(JSX_PLACEHOLDER, "{…}")
                if segments(text, ".jsxtext"):
                    depth = jsx_expr_mask(line[begin:], 0)[1]
                    exprs = {}
                    for n in range(i + 1, k):
                        exprs[n + 1], depth = jsx_expr_mask(lines[n], depth)
                    yield i + 1, k + 1, text, exprs
        i = k


def merge_jsx_runs(entries, root):
    """줄 entries에 여러 줄 JSX 문구를 시작 줄 위치로 한 번씩 넣고, 그 문구의 중간 줄은 {표현식} 안만 남긴다.

    문구의 줄 범위에 entries 줄이 하나라도 있으면 문구 전체를 본다(--file·diff·untracked 공통).
    시작·끝 줄은 같은 줄의 속성 문자열을 위해 남긴다.
    """
    numbers = {}
    for where, ext, _ in entries:
        if ext in JSX_MULTILINE_EXTS:
            rel, _, number = where.rpartition(":")
            numbers.setdefault(rel, set()).add(int(number))
    runs = {}
    for rel, touched in numbers.items():
        try:
            with open(os.path.join(root, rel), encoding="utf-8", errors="replace") as fh:
                source = fh.read().splitlines()
        except OSError:
            continue
        ext = os.path.splitext(rel)[1].lower()
        runs[rel] = [run for run in jsx_text_runs(source, ext) if any(run[0] <= n <= run[1] for n in touched)]
    if not any(runs.values()):
        return entries
    merged = []
    emitted = set()
    for entry in entries:
        rel, _, number = entry[0].rpartition(":")
        for start, end, text, exprs in runs.get(rel, []) if entry[1] in JSX_MULTILINE_EXTS else []:
            if start <= int(number) <= end:
                if (rel, start) not in emitted:
                    emitted.add((rel, start))
                    merged.append((f"{rel}:{start}", ".jsxtext", text))
                if int(number) in exprs:
                    entry = (entry[0], entry[1], exprs[int(number)])
        merged.append(entry)
    return merged


def sentence_style(sentence):
    tail = TRAILING.sub("", sentence)
    if not HANGUL.search(tail[-1:] if tail else ""):
        return None
    if FORMAL_END.search(tail):
        return "formal"
    if POLITE_END.search(tail):
        last_word = tail.split()[-1] if tail.split() else tail
        if last_word in NOT_ENDING_YO:
            return None
        return "polite"
    return None


JOSA_PAIRS = (("을", "를"), ("이", "가"), ("은", "는"), ("과", "와"), ("이랑", "랑"), ("으로", "로"))


def has_batchim(word):
    ch = word[-1:] if word else ""
    return bool(ch) and "가" <= ch <= "힣" and (ord(ch) - 0xAC00) % 28 != 0


def fix_josa(word, josa):
    """바꾼 낱말 뒤 조사를 받침에 맞춘다(공고을 → 공고를)."""
    for with_b, without_b in JOSA_PAIRS:
        if josa in (with_b, without_b):
            if with_b == "으로" and word and (ord(word[-1]) - 0xAC00) % 28 == 8:
                return "로"  # ㄹ 받침은 '로'
            return with_b if has_batchim(word) else without_b
    return josa


def fix_copula(word, rest):
    """서술격 조사 '이(다)' 뒤 어미를 받침에 맞춘다(공고이에요 → 공고예요)."""
    if has_batchim(word):
        return "이" + ("에요" if rest == "예요" else rest)
    return "예요" if rest in ("에요", "예요") else rest


# 금지어 뒤에 붙어도 같은 낱말로 보는 조사·어미 조각. 조각을 이어 붙인 것만 허용하고(회원들의·포지션이었어요),
# 그 밖의 한글이 이어지면 다른 낱말이다(회원 ⊄ 회원가입·회원님). 합성어와 겹치는 한 글자 어미(서·지·시)는
# 앞말이 붙은 꼴(으로서·인지·이시)로만 둔다.
SUFFIX_TOKENS = sorted(set((
    "들", "은", "는", "이", "가", "을", "를", "의", "에", "에서", "에게", "께", "께서", "한테", "한테서", "와", "과",
    "도", "만", "로", "으로", "로서", "으로서", "랑", "이랑", "하고", "부터", "까지", "보다", "처럼", "마다", "조차",
    "밖에", "뿐", "만큼", "끼리", "나", "이나", "든", "이든", "요", "에요", "예요", "야", "이야", "다", "고", "라", "며",
    "면", "지만", "죠", "니", "니까", "네요", "세요", "이시", "이신", "인", "인지", "일", "임", "인데", "입니다", "입니까",
    "었", "였", "어요", "어서", "여서", "습니다", "는데", "서요",
)), key=len, reverse=True)
TERM_SUFFIX = "(?:" + "|".join(SUFFIX_TOKENS) + ")*"
# 받침 없는 말 뒤에서 서술격 조사 '이'가 빠지는 꼴(공고지만·공고였어요). 받침 있는 말로 바꾸면 '이'를 되살린다.
COPULA_TAILS = ("에요", "예요", "었", "였", "야", "다", "고", "라", "며", "면", "지", "죠", "니", "나", "든", "랑", "세요", "시", "신", "네요")
JOSA_HEAD = re.compile(r"(으로|이랑|을|를|이|가|은|는|과|와|랑|로)")


# 조사로 시작하는 금지 표현('에 대한', '를 통해', '뿐만 아니라')은 늘 앞말에 붙어 나오므로 앞 경계를 보지 않는다.
PARTICLE_HEAD = re.compile(r"^(?:에서|에게|으로|뿐만|에|를|을|와|과|로|의|뿐)\s")


# 어미·보조 용언으로 시작하는 금지 표현('되어졌어요', '하시겠어요', '해드릴게요')도 늘 앞말에 붙어 나온다. 명사 항목('유저', '확인')은 해당하지 않는다.
ENDING_HEAD = re.compile(r"^(?:되어|되었|됐|돼|하시|하실|해드|해주|해 주|드리|드려|시겠|어졌|여졌)")


def term_pattern(bad, origin="용어집"):
    """판정과 치환이 함께 쓰는 금지어 경계. 한글은 앞에 한글이 없고 뒤에는 조사·어미만, 영문은 영숫자 경계.
    명사 항목은 용어집이든 금지 표현 절이든 다른 낱말 안에 든 글자(회원 ⊄ 회원가입, 유저 ⊄ 슈퍼유저)를 잡지 않도록 앞 경계를 지킨다.
    조사(PARTICLE_HEAD)·어미·보조 용언(ENDING_HEAD)으로 시작하는 표현은 어느 절이든 앞말에 붙어 나오므로 앞 경계를 보지 않는다."""
    if HANGUL.search(bad):
        head = "" if PARTICLE_HEAD.match(bad) or ENDING_HEAD.match(bad) else r"(?<![가-힣])"
        return re.compile(head + re.escape(bad) + r"(" + TERM_SUFFIX + r")(?![가-힣])", re.I)
    # Python의 \b는 한글도 단어 글자로 봐서 'CV를'을 놓친다. 영숫자만 경계로 본다.
    return re.compile(r"(?<![A-Za-z0-9_])" + re.escape(bad) + r"(?![A-Za-z0-9_])(" + TERM_SUFFIX + r")", re.I)


def fix_suffix(good, rest):
    """바뀐 낱말 바로 뒤 조사·서술격 조사를 받침에 맞춘다(공고을 → 공고를, 공고이지만 → 공고지만)."""
    if not rest:
        return rest
    batchim = has_batchim(good)
    if rest.startswith("이") and len(rest) > 1 and not JOSA_HEAD.fullmatch(rest[:2]):
        # '이' 다음에 한글이 더 오면 주격 '이'가 아니라 서술격 조사거나 '이나·이든·이며' 같은 조사다.
        if batchim:
            return rest
        tail = rest[1:]
        if tail.startswith("에요"):
            return "예요" + tail[2:]
        if tail.startswith("었"):
            return "였" + tail[1:]
        if tail.startswith("어"):
            return "여" + tail[1:]
        return tail
    if batchim:
        if rest.startswith("예요"):
            return "이에요" + rest[2:]
        if rest.startswith("였"):
            return "이었" + rest[1:]
        if rest.startswith("여"):
            return "이어" + rest[1:]
        if rest.startswith(COPULA_TAILS) and not JOSA_HEAD.match(rest):
            return "이" + rest
    m = JOSA_HEAD.match(rest)
    if m:
        return fix_josa(good, m.group(1)) + rest[m.end():]
    return rest


def check_segment(seg, rules):
    found = []
    matches = []
    for bad, good, origin in rules["terms"]:
        matches.extend((m.start(), m.end(), bad, good, origin) for m in term_pattern(bad, origin).finditer(seg))
    # 겹치면 먼저 시작하고 더 긴 금지어 하나만: '스카웃 제안'이 '스카웃'을 덮는다.
    chosen = {}
    last_end = -1
    for start, end, bad, good, origin in sorted(matches, key=lambda x: (x[0], -(x[1] - x[0]))):
        if start < last_end:
            continue
        last_end = end
        chosen.setdefault((bad, good, origin), set()).add(start)
    for (bad, good, origin), starts in chosen.items():
        fix = ""
        if good:
            fix = term_pattern(bad, origin).sub(
                lambda m: good + fix_suffix(good, m.group(1)) if m.start() in starts else m.group(0), seg)
        rule = f"{origin}: '{bad}'" + (f" → '{good}'" if good else " 사용 금지")
        found.append((fix, rule))
    want = rules["style"]
    if want:
        for sentence in SENTENCE_SPLIT.split(seg):
            got = sentence_style(sentence.strip())
            if got and got != want:
                name = "해요체" if want == "polite" else "합니다체"
                found.append(("", f"종결 어미: {name}로 통일 ('{TRAILING.sub('', sentence.strip())[-6:]}')"))
    return found


def git_ok(root, *args):
    return subprocess.run(["git", "-C", root, *args], capture_output=True, text=True, timeout=30).returncode == 0


def is_ui_path(rel, doc_rel=None):
    """화면 문구가 들어 있을 만한 파일인가. 문서·테스트·빌드 산출물과 규칙 문서 자체는 뺀다."""
    low = rel.lower()
    if doc_rel and os.path.normpath(rel) == os.path.normpath(doc_rel):
        return False
    if os.path.splitext(low)[1] not in UI_EXTS or any(d in low for d in SKIP_DIRS):
        return False
    return not any(p in part for part in low.split("/") for p in SKIP_PARTS)


def iter_lines(args, root, doc_rel=None, excludes=None, targets=None):
    """(위치, 확장자, 줄) 을 낸다. diff는 추가된 줄만 새 파일 기준 줄번호로, untracked 파일은 전체를."""
    if args.text is not None:
        # --text 를 여러 번 주면 모두 검사한다. 줄 번호는 이어서 센다.
        lines = [line for text in args.text for line in text.splitlines()]
        for i, line in enumerate(lines, 1):
            yield f"text:{i}", "", line
        return
    if args.file:
        path = args.file if os.path.isabs(args.file) else os.path.join(root, args.file)
        ext = os.path.splitext(path)[1].lower()
        rel = os.path.relpath(path, root)
        with open(path, encoding="utf-8", errors="replace") as fh:
            for i, line in enumerate(fh, 1):
                if not excluded_path(rel, excludes):
                    yield f"{rel}:{i}", ext, line.rstrip("\n")
        return
    untracked = []
    if args.diff_file:
        with open(args.diff_file, encoding="utf-8", errors="replace") as fh:
            diff = fh.read()
    else:
        # BASE가 없으면 HEAD 대비 — stage한 변경도 포함한다. untracked 새 파일은 git diff에 안 나오므로 따로 붙인다.
        base = args.diff or ("HEAD" if git_ok(root, "rev-parse", "--verify", "-q", "HEAD") else "")
        cmd = ["git", "-C", root, "diff", "--no-ext-diff", "--no-color", "--unified=0"]
        cmd += [base] if base else ["--cached"]
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        if res.returncode != 0:
            sys.stderr.write(res.stderr)
            sys.exit(2)
        diff = res.stdout
        others = subprocess.run(["git", "-C", root, "ls-files", "--others", "--exclude-standard"],
                                capture_output=True, text=True, timeout=60)
        untracked = others.stdout.splitlines()
    path, lineno = "", 0
    for line in diff.splitlines():
        if line.startswith("+++ "):
            path = line[4:].strip()
            path = path[2:] if path.startswith("b/") else path
            continue
        m = re.match(r"^@@ -\S+ \+(\d+)", line)
        if m:
            lineno = int(m.group(1))
            continue
        if line.startswith("+") and path and path != "/dev/null" and inspected(path, doc_rel, excludes, targets):
            yield f"{path}:{lineno}", os.path.splitext(path)[1].lower(), line[1:]
            lineno += 1
    for rel in untracked:
        if not inspected(rel, doc_rel, excludes, targets):
            continue
        try:
            with open(os.path.join(root, rel), encoding="utf-8", errors="replace") as fh:
                for i, line in enumerate(fh, 1):
                    yield f"{rel}:{i}", os.path.splitext(rel)[1].lower(), line.rstrip("\n")
        except OSError:
            continue


def inspected(rel, doc_rel, excludes, targets):
    """diff·untracked 경로를 검사하는가: 화면 문구 파일이고, 대상 경로가 있으면 그 안이며, 제외 경로가 아니다."""
    return (is_ui_path(rel, doc_rel) and (not targets or excluded_path(rel, targets))
            and not excluded_path(rel, excludes))


def excluded_path(rel, patterns):
    normalized = os.path.normpath(rel).replace(os.sep, "/")
    return any(fnmatch.fnmatchcase(normalized, pattern) or normalized.startswith(pattern.rstrip("/") + "/")
               for pattern in (patterns or []))


def cell(text):
    return text.replace("|", "\\|").replace("\n", " ") or "—"


def read_file(path):
    if not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def manifest_rules(root):
    """manifest의 ux_writing.rules 위치 (출처, 경로, manifest). 키가 없으면 None, manifest 위반이면 False."""
    try:
        with open(os.path.join(root, ".ai-harness", "harness.json"), encoding="utf-8") as fh:
            manifest = json.load(fh)
    except (OSError, ValueError):
        return None
    if not isinstance(manifest, dict) or "ux_writing" not in manifest:
        return None
    res = subprocess.run(["bash", os.path.join(SCRIPTS_DIR, "harness-manifest.sh"), "ux-writing", "--root", root],
                         capture_output=True, text=True, encoding="utf-8", timeout=60)
    sys.stderr.write(res.stderr)
    if res.returncode != 0:
        return False
    parts = res.stdout.rstrip("\n").split("\t", 2)
    if len(parts) != 3 or parts[0] != "rules":
        return None
    return parts[1], parts[2], manifest


def resolve_product_path(root, product_path):
    """product_repo.path를 harness-manifest.sh product-repo와 같은 규칙(링크된 worktree면 메인 worktree 기준도)으로 해석한다(#955).
    경고는 manifest_rules가 넘긴 ux-writing stderr 한 번으로 충분해 여기서는 버린다. 호출이 실패하면 root 기준으로 붙인다."""
    resolved = ""
    try:
        res = subprocess.run(["bash", os.path.join(SCRIPTS_DIR, "harness-manifest.sh"), "product-repo", "--root", root],
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, encoding="utf-8", timeout=60)
        if res.returncode == 0:
            resolved = res.stdout.split("\n", 1)[0]
    except (OSError, subprocess.SubprocessError):
        pass
    path = resolved or product_path
    return path if os.path.isabs(path) else os.path.join(root, path)


def git_out(root, *args):
    res = subprocess.run(["git", "-C", root, *args], capture_output=True, text=True, timeout=30)
    return res.stdout.strip() if res.returncode == 0 else ""


def code_base_branch(root, name):
    """코드 저장소 기준 브랜치 이름(#1009). fetch 없이 upstream 추적 설정 → 러너 fork_scan과 같은 갈라진 브랜치 판정 순이다.
    fork 후보는 develop · origin/HEAD 대상 · main · master · origin/release/* · origin/hotfix/*(이름순) 중 origin에 있는 것이고,
    지금 브랜치와 같은 이름의 release/hotfix는 뺀다. <후보>..HEAD 커밋 수가 가장 적은 후보가 둘 이상이면 정하지 않는다."""
    if not name:
        return ""
    upstream = git_out(root, "for-each-ref", "--format=%(upstream)", f"refs/heads/{name}")
    if upstream.startswith("refs/remotes/"):
        upstream = upstream[len("refs/remotes/"):].partition("/")[2]
    elif upstream.startswith("refs/heads/"):
        upstream = upstream[len("refs/heads/"):]
    if upstream and upstream != name:
        return upstream
    remote = git_out(root, "for-each-ref", "--format=%(refname:lstrip=3)", "refs/remotes/origin/").splitlines()
    head = git_out(root, "symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD")
    head = head[len("origin/"):] if head.startswith("origin/") else head
    order = ["develop", head, "main", "master"] + sorted(
        (r for r in remote if r.startswith(("release/", "hotfix/"))), key=lambda r: r.encode())
    best, best_n, tie, seen = "", None, False, set()
    for c in order:
        if not c or c == "HEAD" or c in seen or c not in remote:
            continue
        seen.add(c)
        if c == name and c.startswith(("release/", "hotfix/")):
            continue
        count = git_out(root, "rev-list", "--count", f"refs/remotes/origin/{c}..HEAD")
        if not count.isdigit():
            continue
        n = int(count)
        if best_n is None or n < best_n:
            best, best_n, tie = c, n, False
        elif n == best_n:
            tie = True
    return "" if tie else best


def product_doc(root, product_path, rel):
    """기획 저장소 정본을 읽기만 한다. (기획 저장소 있음, 문서 내용 또는 None, 읽은 ref 표시 이름)."""
    product = resolve_product_path(root, product_path)
    if not os.path.isdir(product) or not git_ok(product, "rev-parse", "--git-dir"):
        return False, None, ""
    # 기획 저장소의 체크아웃·pull 상태에 따라 정본이 달라지지 않게 origin 쪽을 먼저 본다(policy-lookup과 같은 기본 브랜치).
    # 같은 이름 브랜치가 없으면 기본 브랜치로 가기 전에 코드 저장소 기준 브랜치 이름으로 한 번 더 찾는다(#1009).
    name = git_out(root, "symbolic-ref", "--short", "-q", "HEAD")
    candidates = [f"refs/remotes/origin/{name}", f"refs/heads/{name}"] if name else []
    base = code_base_branch(root, name)
    if base:
        candidates += [f"refs/remotes/origin/{base}", f"refs/heads/{base}"]
    candidates += ["refs/remotes/origin/HEAD", "HEAD"]
    ref = next(c for c in candidates if git_ok(product, "rev-parse", "--verify", "-q", f"{c}^{{commit}}"))
    shown = git_out(product, "rev-parse", "--abbrev-ref", ref) or ref
    res = subprocess.run(["git", "-C", product, "show", f"{ref}:{rel}"],
                         capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=30)
    return True, (res.stdout if res.returncode == 0 else None), shown


def section_body(lines, line_filter=None):
    return [line.rstrip() for line in lines if line.strip() and (line_filter is None or line_filter.match(line))]


def warn_drift(canonical, local, label):
    a, b = split_sections(canonical), split_sections(local)
    differ = [key for key, line_filter in COMMON_SECTIONS
              if section_body(a.get(key, []), line_filter) != section_body(b.get(key, []), line_filter)]
    if differ:
        sys.stderr.write(f"ux-writing: 로컬 복사본 {DEFAULT_DOC}가 정본 {label}과 다릅니다 ({', '.join(differ)})"
                         " — 판정은 정본 기준\n")


def resolve_doc(args, root):
    """규칙 문서 (표시 경로, 내용 또는 None). manifest 위반이면 None을 낸다(호출부가 exit 2)."""
    if args.doc is not None:
        doc = args.doc if os.path.isabs(args.doc) else os.path.join(root, args.doc)
        return os.path.relpath(doc, root), read_file(doc)
    found = manifest_rules(root)
    if found is False:
        return None
    if found is None:
        return DEFAULT_DOC, read_file(os.path.join(root, DEFAULT_DOC))
    source, rel, manifest = found
    if source != "product_repo":
        return rel, read_file(os.path.join(root, rel))
    local = read_file(os.path.join(root, DEFAULT_DOC))
    exists, text, ref = product_doc(root, str((manifest.get("product_repo") or {}).get("path", "")), rel)
    if not exists:
        return DEFAULT_DOC, local
    label = f"product_repo:{rel}"
    if text is not None and local is not None:
        warn_drift(text, local, label)
    return f"{label} @ {ref}", text


def cmd_check(args):
    root = os.path.abspath(args.root)
    resolved = resolve_doc(args, root)
    if resolved is None:
        return 2
    doc_rel, doc_text = resolved
    if doc_text is None:
        msg = f"미채점: UX 라이팅 규칙 문서가 없습니다 ({doc_rel}). /ux-writing-builder로 먼저 만드세요."
        print(json.dumps({"scored": False, "doc": doc_rel, "reason": msg}, ensure_ascii=False) if args.json else msg)
        return 3
    rules = parse_doc_text(doc_text)
    findings = []
    entries = merge_jsx_runs(list(iter_lines(args, root, doc_rel, rules["excludes"], rules["targets"])), root)
    logical = []
    block = []
    block_where = None
    diff_blocks = []
    covered = {}
    if args.diff is not None or args.diff_file:
        changed = {}
        for where, ext, _ in entries:
            if ext in (".java", ".kt"):
                path, _, number = where.rpartition(":")
                changed.setdefault(path, set()).add(int(number))
        for rel, numbers in changed.items():
            try:
                with open(os.path.join(root, rel), encoding="utf-8", errors="replace") as fh:
                    source = fh.read().splitlines()
            except OSError:
                continue
            start = None
            parts = []
            for number, source_line in enumerate(source, 1):
                if start is None and '"""' in source_line:
                    before, remainder = source_line.split('"""', 1)
                    if '"""' in remainder:
                        text = remainder.split('"""', 1)[0]
                        if number in numbers:
                            diff_blocks.append((f"{rel}:{number}", ".textblock", text))
                            covered.setdefault(rel, set()).add(number)
                    else:
                        start = number
                        parts = [remainder]
                    continue
                if start is not None:
                    if '"""' in source_line:
                        parts.append(source_line.split('"""', 1)[0])
                        touched = [n for n in numbers if start <= n <= number]
                        if touched:
                            diff_blocks.append((f"{rel}:{touched[0]}", ".textblock", " ".join(parts)))
                            covered.setdefault(rel, set()).update(touched)
                        start = None
                        parts = []
                    else:
                        parts.append(source_line)
    if diff_blocks:
        entries = [entry for entry in entries if not (
            entry[1] in (".java", ".kt") and
            int(entry[0].rsplit(":", 1)[1]) in covered.get(entry[0].rsplit(":", 1)[0], set()))]
    for where, ext, line in entries:
        if ext in (".java", ".kt") and (block or ('"""' in line and not is_comment(line.strip(), ext))):
            if not block:
                block_where = where
                line = line.split('"""', 1)[1]
            if '"""' in line:
                block.append(line.split('"""', 1)[0])
                logical.append((block_where, ".textblock", " ".join(block)))
                block = []
                block_where = None
            else:
                block.append(line)
            continue
        logical.append((where, ext, line))
    if block:
        logical.append((block_where, ".textblock", " ".join(block)))
    logical.extend(diff_blocks)
    for where, ext, line in logical:
        for seg in segments(line, ext):
            for fix, rule in check_segment(seg, rules):
                findings.append({"where": where, "text": seg, "fix": fix, "rule": rule})
    product = doc_rel.startswith("product_repo:")
    if args.json:
        out = {"scored": True, "doc": doc_rel, "rules": {"terms": len(rules["terms"]), "style": rules["style"]},
               "findings": findings}
        print(json.dumps(out, ensure_ascii=False, indent=2))
    else:
        print("| 위치 | 원문 | 수정안 | 위반 규칙 |")
        print("|---|---|---|---|")
        for f in findings:
            print(f"| {cell(f['where'])} | {cell(f['text'])} | {cell(f['fix'])} | {cell(f['rule'])} |")
        style = {"polite": "해요체", "formal": "합니다체"}.get(rules["style"], "지정 안 함")
        print(f"\n결정적 위반 {len(findings)}건 (용어 규칙 {len(rules['terms'])}개, 종결 어미 {style})")
        if product:
            print(f"규칙 문서: {doc_rel}")
    return 1 if findings else 0


def ui_files(root, paths):
    if paths:
        res = subprocess.run(["git", "-C", root, "ls-files", "--", *paths], capture_output=True, text=True, timeout=60)
    else:
        res = subprocess.run(["git", "-C", root, "ls-files"], capture_output=True, text=True, timeout=60)
    for rel in res.stdout.splitlines():
        if is_ui_path(rel):
            yield rel


def cmd_extract(args):
    """빌더가 근거로 쓰는 기존 문구 실측: 종결 어미 분포와 문구 목록(위치 포함)."""
    root = os.path.abspath(args.root)
    counts = {"polite": [], "formal": []}
    items = []
    for rel in ui_files(root, args.paths):
        ext = os.path.splitext(rel)[1].lower()
        try:
            with open(os.path.join(root, rel), encoding="utf-8", errors="replace") as fh:
                lines = fh.read().splitlines()
        except OSError:
            continue
        runs = {}
        exprs = {}
        for start, _, text, run_exprs in jsx_text_runs(lines, ext):
            runs[start] = text
            exprs.update(run_exprs)
        for i, line in enumerate(lines, 1):
            found = segments(runs[i], ".jsxtext") if i in runs else []
            found += segments(exprs.get(i, line), ext)
            for seg in found:
                if not HANGUL.search(seg):
                    continue
                where = f"{rel}:{i}"
                items.append({"where": where, "text": seg})
                for sentence in SENTENCE_SPLIT.split(seg):
                    style = sentence_style(sentence.strip())
                    if style:
                        counts[style].append({"where": where, "text": seg})
    if args.json:
        print(json.dumps({"segments": len(items), "polite": len(counts["polite"]), "formal": len(counts["formal"]),
                          "items": items[: args.limit]}, ensure_ascii=False, indent=2))
        return 0
    print(f"한글 문구 {len(items)}개 · 해요체 문장 {len(counts['polite'])} · 합니다체 문장 {len(counts['formal'])}")
    for key, name in (("polite", "해요체"), ("formal", "합니다체")):
        for ex in counts[key][:5]:
            print(f"  {name} 예: {ex['where']}  {ex['text']}")
    print()
    for it in items[: args.limit]:
        print(f"{it['where']}\t{it['text']}")
    if len(items) > args.limit:
        print(f"... {len(items) - args.limit}개 더 (--limit로 늘림)")
    return 0


def main(argv):
    parser = argparse.ArgumentParser(prog="ux-writing-lint.py", description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="cmd")
    chk = sub.add_parser("check", help="규칙 문서로 문구 검사")
    chk.add_argument("--root", default=".")
    chk.add_argument("--doc", default=None)
    chk.add_argument("--json", action="store_true")
    src = chk.add_mutually_exclusive_group(required=True)
    src.add_argument("--text", action="append")
    src.add_argument("--file")
    src.add_argument("--diff", nargs="?", const="", metavar="BASE")
    src.add_argument("--diff-file")
    ext = sub.add_parser("extract", help="기존 문구 실측")
    ext.add_argument("--root", default=".")
    ext.add_argument("--limit", type=int, default=300)
    ext.add_argument("--json", action="store_true")
    ext.add_argument("paths", nargs="*")
    try:
        args = parser.parse_args(argv)
    except SystemExit as exc:
        return 2 if exc.code else 0
    if args.cmd == "check":
        return cmd_check(args)
    if args.cmd == "extract":
        return cmd_extract(args)
    parser.print_usage(sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
