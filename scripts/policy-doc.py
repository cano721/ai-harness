#!/usr/bin/env python3
"""정책 문서의 절 번호·목차·내부 참조를 맞추고, 문장을 다듬은 앞뒤의 값과 새 미정 표기를 검사한다(#1226).

/policy-sync가 변경안을 보여 주기 전에 돌린다. 기계가 확정할 수 있는 것만 고치고, 확정할 수 없으면 쓰지 않고 멈춘다 —
추측으로 참조를 바꾸면 정책의 뜻이 달라진다. 같은 입력이면 같은 결과를 낸다.

  renumber  FILE [--write]                              절 번호·목차·내부 참조 맞추기(기본은 diff만 출력)
  values    --before FILE --after FILE [--term 용어]...  숫자·조건·고유 명칭이 그대로인지 비교
  undecided --after FILE [--before FILE] [--marker 표기]...  새로 생긴 미정 표기 찾기

renumber의 절은 `1.`·`1.2`·`1.2.` 꼴 번호가 붙은 ATX 제목이다. 옛 번호를 이름표로 써서 새 번호에 대응시키므로,
새 절은 문서에 없는 번호(예: 99.)로 넣는다. 깊이는 제목 단계로 정한다. 첫 절이 0.이면 0부터 세고, 번호 붙은 H1이
하나뿐이면 문서 묶음의 장 번호로 보고 그대로 둔다. 앵커는 GitHub 방식이다. 목차에서 번호 없는 제목은 이미 있던 것만 남긴다.

종료 코드: 0 문제 없음(--write 성공 포함), 1 바꿀 것·달라진 값·새 표기 있음, 2 잘못된 인자 또는 읽고 쓸 수 없는 파일,
3 확정할 수 없는 참조·번호(renumber만, 파일은 그대로).
"""
import argparse
import collections
import difflib
import os
import re
import sys
import unicodedata
import urllib.parse

NUM = r"\d{1,3}(?:\.\d{1,3})*"
HEADING = re.compile(r"^( {0,3}(#{1,6})[ \t]+)(.*?)([ \t]*)$")
# 점이 없는 숫자(## 2026 정책)와 네 자리 숫자는 절 번호가 아니다.
SECTION_NUM = re.compile(r"^(\d{1,3}(?:\.\d{1,3})+|\d{1,3}(?=\.))(\.?)(?=[ \t]|$)[ \t]*")
FENCE = re.compile(r"^[ \t>]*(`{3,}|~{3,})(.*)$")
TOC_TITLES = {"목차", "table of contents", "contents"}
TOC_MACRO = re.compile(r"^\s*(\[\[?_?toc_?\]\]?|\{:toc\})\s*$", re.I)

LINK_TEXT = r"\[((?:[^\[\]]|\[[^\[\]]*\])*)\]"
LINK = re.compile(LINK_TEXT + r"\(\s*<?([^()\s<>]*(?:\([^()\s]*\)[^()\s<>]*)*)>?[^()]*\)")
# 본문 링크가 아닌 앵커: 참조 정의와 HTML 링크
OTHER_ANCHOR = re.compile(r"(?:^ {0,3}\[[^\]]+\]:\s*<?|\bhref=[\"'])([^\s>\"']*#[^\s>\"']+)")
EXPLICIT_ID = re.compile(r"\b(?:id|name)=[\"']([^\"']+)[\"']|\{#([^}\s]+)\}")

# 숫자 뒤 단위. 긴 것부터 맞춘다.
UNITS = sorted((
    "영업일 개월 개년 번째 회차 시간 주일 가지 차례 사람 단계 자리 페이지 포인트 퍼센트 킬로미터 미터 센티미터 그램 킬로그램 리터 "
    "일 주 달 월 년 시 분 초 번 회 개 명 인 건 원 장 권 대 배 살 세 쪽 줄 곳 편 절 조 항 호 층 평 박 점 위 차 해 급 "
    "엔 유로 위안 인치 라인 m² m³ km² cm² cm³ % ％ %p ‰ °C ℃ KB MB GB TB kB kg km cm mm ms ml mL px pt kWh USD KRW EUR JPY g m s h L"
).split(), key=len, reverse=True)
UNIT = "(?:" + "|".join(map(re.escape, UNITS)) + ")"
SCALE = "[십백천만억조]+"
CONDITION_WORDS = "이상|이하|초과|미만|이내|이전|이후|까지|부터"
# 조사·어미는 이어 붙는다(밖에는, 에게만). 겹쳐 만들 수 있는 것(이+라면)은 따로 두지 않는다.
PARTICLES = (r"(?:이었다|였다|이다|입니다|입니까|이고|이며|이면서|이면|이나|이거나|이든지|이든|이지만|이므로|이니까|이니|이어야|여야|이어서|여서|"
             r"라면|라고|라서|라야|라|지만|란|랑|임|인지|인데|인|일|이|에서|에게|에겐|에|엔|께서|께|한테|으로|로|서|써|은|는|가|을|를|의|과|와|도|만큼|만|"
             r"마다|마저|조차|밖에|뿐|하고|처럼|동안|간|전|후|뒤|안|내|중|당|씩|쯤|정도|가량|남짓|보다|어치|치|짜리|째)")
# 띄어 쓴 단위는 다른 낱말의 첫 글자일 수 있다(3 일반 → 일). 뒤에 조사·조건이 오거나 낱말이 끝날 때만 단위다.
WORD_END = rf"(?=[^가-힣A-Za-z]|$|{CONDITION_WORDS}|{PARTICLES}+(?:[^가-힣]|$|{CONDITION_WORDS}))"
# 단위 글자로 시작하는 다른 낱말('한 회원'을 세지 않으려고 본다). 여기에도 조사 목록에도 없는 꼬리는 낱말째 단위로 남겨 비교한다 — 모르는 어미 때문에 값을 놓치지 않는다.
OTHER_WORD = (
    r"(?:개(?:요|인|념|발|선|별|정|편|설|통|시|최|방|봉)|대(?:상|금|기|표|응|리|여|출|체|행|신|책|화)|일(?:반|정|부|괄|시|자|상)|"
    r"주(?:문|소|요|제|체|택|민|행|말|관|기|석)|월(?:별|급|세)|원(?:칙|본|금|격|래|활|천|문)|시(?:스템|행|작|점|험|정|설|장|세)|"
    r"분(?:류|야|석|할|리|쟁|실|배|담)|초(?:과|기|대|안|본)|번(?:호|역)|회(?:원|사|계|복|수|신|피)|명(?:칭|시|령|단|세|확)|"
    r"인(?:증|원|상|하|터|쇄|적|수|력)|건(?:물|강|설|축)|장(?:소|애|기|치|바|비|부|점)|권(?:한|리|장|고)|배(?:송|경|정|포|달|너|제|우)|"
    r"세(?:금|부|션|칙|무|율)|편(?:의|집|성|리)|절(?:차|감)|조(?:건|회|정|항|직|치|합|사)|항(?:목|공)|호(?:출|환|텔|스트)|평(?:가|균|점)|"
    r"점(?:검|수|포|유|심)|위(?:치|험|반|임|약|탁)|차(?:단|감|량|이|액|별|등)|해(?:지|외|당|제|결|석|소)|급(?:여|식)|달(?:성|력)|"
    r"통(?:합|신|화|보|계|지|장)|병(?:원|합|행)|벌(?:금|칙|점)|잔(?:액|여))")
KO_UNIT = "(?:" + "|".join(u for u in UNITS if re.fullmatch("[가-힣]+", u)) + ")"
# 목록에 없는 낱말도 숫자 바로 뒤에 오면 단위로 남긴다(3 weeks, 10 톤). 단위인지 가려내려다 놓치는 것보다 사람이 한 번 더 보는 편이 낫다.
FOREIGN_WORD = r"[^\W\d_가-힣ㄱ-ㅎㅏ-ㅣ]+"
TIME_UNIT = r"(?i:days?|weeks?|months?|quarters?|years?|hours?|minutes?|seconds?)(?![A-Za-z])"
NEXT_WORD = (rf"(?:{SCALE})?[ -]?(?:(?:{FOREIGN_WORD}[ -]){{0,2}}{TIME_UNIT}|{FOREIGN_WORD})"
             rf"|(?:{SCALE})?[ ](?:{SCALE} ?)?(?!(?:및|또는|혹은|그리고)(?![가-힣]))(?:(?:영업|근무|업무) )?[가-힣]+"
             rf"|(?:{SCALE})?[ ]?(?:[$₩€£¥](?! ?\d)|[°℉㎀-㏟][A-Za-z]*)")
# 이름표로 쓴 숫자 뒤의 낱말은 단위가 아니다: § 3 규정, ## 1.2 개요, OAuth2 로그인, UTF-8 방식, 날짜와 시각.
LABEL_BEFORE = re.compile(r"(?:§ ?|[A-Za-z_]-?|(?<!\d)\d{4}-\d{1,2}-|(?<!\d)\d{1,2}:)$")
HEADING_BEFORE = re.compile(r"^ {0,3}#{1,6} $")
# 영문자에 붙은 숫자(v1.2, tier1)도 값이다. .5는 소수지만 문장 끝 마침표에 붙은 숫자(한다.5일)는 아니다.
NUMBER = re.compile(
    r"(?P<cur>[$₩€£¥]?)(?P<sign>(?<![\w)\]])[+\-−])?(?P<cur2>[$₩€£¥]?)"
    r"(?P<num>\d{1,3}(?:,\d{3})+(?!\d)(?:\.\d+)?|\d+(?:\.\d+)*|(?<![\w.)\]])\.\d+)"
    rf"(?P<unit>(?:{SCALE} ?)?{UNIT}{WORD_END}|[ \t](?:{SCALE} ?)?{UNIT}{WORD_END}"
    rf"|(?P<word>{NEXT_WORD})|{SCALE}{WORD_END}"
    rf"|%p|[%％‰℃]|[가-힣]+)?")
KO_ONES = {"한": 1, "두": 2, "세": 3, "석": 3, "네": 4, "넉": 4, "다섯": 5, "여섯": 6, "일곱": 7, "여덟": 8, "아홉": 9}
KO_TENS = {"열": 10, "스물": 20, "서른": 30, "마흔": 40, "쉰": 50, "예순": 60, "일흔": 70, "여든": 80, "아흔": 90}
KO_NUMBERS = {**KO_ONES, **KO_TENS, "스무": 20, **{t + o: a + b for t, a in KO_TENS.items() for o, b in KO_ONES.items()}}
KO_DAY_ONES = {"하루": 1, "이틀": 2, "사흘": 3, "나흘": 4, "닷새": 5, "엿새": 6, "이레": 7, "여드레": 8, "아흐레": 9}
KO_DAYS = {**KO_DAY_ONES, "하룻": 1, "열흘": 10, "보름": 15, **{"열" + d: 10 + n for d, n in KO_DAY_ONES.items()}}
COUNTERS = ("(?:영업일|페이지|번째|주일|자리|글자|종류|마리|켤레|차례|사람|가지|시간|개월|단계|번|회|개|명|분|시|달|주|해|건|곳|장|권|대|배|살|쪽|줄|편|박|잔|병|통|벌|칸|층)")
# '한 회원'의 한은 수보다 꾸밈말에 가까워 다른 낱말 앞에서는 세지 않는다. 두·세는 낱말을 가리지 않고 센다(두 회원 → 세 회원).
KO_NUMBER = re.compile(
    rf"(?<![가-힣])(?!한시적|한해서|세분[화하한할해된되될류])({'|'.join(sorted(KO_NUMBERS, key=len, reverse=True))})[ \t]?"
    rf"({COUNTERS}{WORD_END}|(?:(?<!한)(?<!한[ \t])|(?!{OTHER_WORD})){COUNTERS}[가-힣]*)")
# 단위 뒤의 조사·어미. 한 글자 어미(두 개면)는 다른 낱말과 헷갈려 단위를 확인한 뒤에만 뗀다.
UNIT_TAIL = re.compile(rf"((?:{SCALE})?(?:{KO_UNIT}|{COUNTERS}))(?:{PARTICLES}|[고다며나면요])+")
# 날수 낱말은 그 자체가 단위까지 든 값이다. 하루빨리·보름달은 날수가 아니다.
KO_DAY = re.compile(rf"(?<![가-힣])({'|'.join(sorted(KO_DAYS, key=len, reverse=True))})(?!빨리|하루|아침|살이|달)")
CONDITION = re.compile(rf"{CONDITION_WORDS}|또는|모두|필수|선택|≥|≧|≤|≦|최소(?!화)|최대(?!화|한(?!도))|최저|최고|오전|오후|직전|직후")
# 3일 전·결제 후. 안전·충전처럼 다른 낱말의 끝 글자는 빼되, 숫자에 붙여 쓴 것(3일전)은 센다.
BEFORE_AFTER = re.compile(rf"(전(?!라도)|후|뒤)(?!하고|치|당)(?:{WORD_END}|(?=이|에|인데|인지|였|예요|대로|끼리))")
CONDITION_SYMBOLS = {"≥": "이상", "≧": "이상", "≤": "이하", "≦": "이하"}
NEGATION = re.compile(r"없|않|(?<!잘)못|불가(?![피결분])|금지|아니|아닌|아닐|아님|아닙|(?<![가-힣])안(?=[ \t]?[되된될됩돼됨하한할합해함])")
NAME_PATTERNS = (
    re.compile(r"(?<!`)(`+)(?!`)(?P<v>.+?)(?<!`)\1(?!`)"),
    re.compile(r"\"(?P<v>[^\"]+)\""), re.compile(r"(?<![A-Za-z0-9])'(?P<v>[^']+)'(?![A-Za-z])"),
    re.compile(r"“(?P<v>[^”]+)”"), re.compile(r"‘(?P<v>[^’]+)’"),
    re.compile(r"「(?P<v>[^」]+)」"), re.compile(r"『(?P<v>[^』]+)』"),
)
LATIN_NAME = re.compile(r"(?<![A-Za-z0-9_])[A-Za-z][A-Za-z0-9_]*(?:[-.][A-Za-z0-9]+)*")

# 이 문서 안의 절을 가리키는 참조. 이어진 목록(§ 3, 4 · 2~3절)은 뒤 번호까지 본다.
NUM_END = r"(?![,.]?\d)"
NOT_VALUE = rf"(?!{UNIT}{WORD_END}(?<!절)|[ \t]{UNIT}{WORD_END}|[ \t]?(?:{CONDITION_WORDS}))"
LIST_SEP = r"[ \t]*(?:[~∼～–,·/]|및|와|과)[ \t]*"
REFERENCE = re.compile(
    rf"(?P<mark>§+[ \t]*{NUM}{NUM_END}(?:{LIST_SEP}{NUM}{NUM_END}{NOT_VALUE})*)"
    rf"|(?<![가-힣])제[ \t]*{NUM}(?:{LIST_SEP}{NUM})*[ \t]*절"
    rf"|(?<![\d.,A-Za-z제])(?P<word>{NUM}(?:{LIST_SEP}{NUM})*)절(?![기차반지])")
# 참조 바로 앞이 다른 문서를 가리키면 그 문서의 절이다.
BEFORE_OTHER = re.compile(
    r"(?:(?P<path>[^\s`\"'()\[\]<>「」『』|]+\.md)(?:#[^\s`)]*)?|https?://\S+|\]\])"
    r"[`\"'*_)\]>」』]*\s*(?:문서)?의?\s*[(|]?\s*$")
AFTER_LINK = re.compile(r"^[`\"'*_)\]>」』]*\s*(?:문서)?의?\s*[(|]?\s*$")
CHAINED = re.compile(r"^\s*(?:[,·~∼～–/]|및|와|과|그리고)?\s*$")


class InputError(Exception):
    """읽고 쓸 수 없는 파일이나 잘못된 값 — exit 2."""


def read_text(path):
    try:
        with open(path, "rb") as f:
            return f.read().decode("utf-8")
    except (OSError, ValueError) as exc:
        raise InputError(f"{path}: 읽을 수 없습니다 ({exc})")


def split_lines(text):
    """줄과 줄 끝을 나눈다. 줄바꿈 방식과 파일 끝 개행을 그대로 되살리려고 줄 끝을 따로 둔다."""
    out = []
    for raw in re.findall(r"[^\n]*\n|[^\n]+", text):
        body = raw.rstrip("\n")
        if raw.endswith("\n") and body.endswith("\r"):
            body = body[:-1]
        out.append((body, raw[len(body):]))
    return out


def opaque_lines(lines):
    """코드 울타리와 머리말(front matter) 안의 줄 번호 집합."""
    skip = set()
    start = 0
    if lines and lines[0].rstrip() == "---":
        for i in range(1, len(lines)):
            if lines[i].rstrip() in ("---", "..."):
                skip.update(range(i + 1))
                start = i + 1
                break
    fence = None
    for i in range(start, len(lines)):
        m = FENCE.match(lines[i])
        if fence:
            skip.add(i)
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and not m.group(2).strip():
                fence = None
        elif m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
            fence = m.group(1)
            skip.add(i)
    return skip


def parse_num(text):
    return tuple(int(p) for p in text.split("."))


def show_num(num):
    return ".".join(map(str, num))


def slugify(title):
    """GitHub 방식 앵커: 마크업을 벗기고 소문자로, 글자·숫자·-·_ 밖은 지우고 공백은 -로."""
    title = LINK.sub(lambda m: m.group(1), EXPLICIT_ID.sub("", title))
    title = re.sub(r"<[^>]+>", "", title).strip().lower()
    return re.sub(r"[^\w\- ]", "", title).replace(" ", "-")


def anchors(titles):
    """제목 순서대로 앵커를 매긴다. 같은 앵커가 또 나오면 -1, -2를 붙인다."""
    seen = collections.Counter()
    out = []
    for title in titles:
        explicit = re.search(r"\{#([^}\s]+)\}", title)
        slug = explicit.group(1) if explicit else slugify(title)
        out.append(f"{slug}-{seen[slug]}" if seen[slug] else slug)
        seen[slug] += 1
    return out


class Heading:
    def __init__(self, line, match):
        self.line = line
        self.prefix, self.level, text, self.tail = match.group(1), len(match.group(2)), match.group(3), match.group(4)
        n = SECTION_NUM.match(text)
        self.num = parse_num(n.group(1)) if n else None
        self.dot = n.group(2) if n else ""
        self.gap = re.search(r"[ \t]*$", n.group(0)).group(0) if n else ""
        self.title = self.new_title = text[n.end():] if n else text
        self.depth = 0
        self.new_num = self.num
        self.new_dot = self.dot
        self.slug = self.new_slug = ""

    def text(self, new=False):
        num, dot, title = (self.new_num, self.new_dot, self.new_title) if new else (self.num, self.dot, self.title)
        return f"{show_num(num)}{dot}{self.gap}{title}" if num else title

    def label(self):
        """목차에 쓸 새 제목(번호 제외): 링크와 닫는 #, {#id}를 벗긴다."""
        title = LINK.sub(lambda m: m.group(1), re.sub(r"[ \t]+#+$", "", self.new_title))
        return re.sub(r"\s*\{#[^}\s]+\}", "", title).strip()


class Renumber:
    def __init__(self, path, text):
        self.path = path
        pairs = split_lines(text)
        self.lines = [p[0] for p in pairs]
        self.ends = [p[1] for p in pairs]
        self.opaque = opaque_lines(self.lines)
        self.issues = {}
        self.headings = []
        for i, line in enumerate(self.lines):
            m = HEADING.match(line) if i not in self.opaque else None
            if m:
                self.headings.append(Heading(i, m))
        self.explicit = {a or b for i, line in enumerate(self.lines) if i not in self.opaque
                         for a, b in EXPLICIT_ID.findall(line)}
        self.labels = {}
        self.blocks = {}

    def issue(self, line, reason):
        self.issues.setdefault((line, reason), None)

    # 번호

    def assign(self):
        stack = []
        numbered = [h for h in self.headings if h.num]
        for h in numbered:
            if h.num in self.labels:
                self.issue(h.line, f"절 번호 {show_num(h.num)}이(가) {self.labels[h.num].line + 1}번째 줄과 겹칩니다")
            else:
                self.labels[h.num] = h
            # 같은 단계 제목에 1.·1.1을 함께 쓰는 문서는 번호 자릿수로 깊이를 가른다.
            while stack and (stack[-1].level > h.level or (stack[-1].level == h.level and stack[-1].depth >= len(h.num))):
                stack.pop()
            h.parent = stack[-1] if stack else None
            h.depth = len(stack) + 1
            if len(h.num) > h.depth:
                self.issue(h.line, f"절 {show_num(h.num)}의 상위 절 제목이 없어 번호를 정할 수 없습니다")
            stack.append(h)
        children = collections.defaultdict(list)
        for h in numbered:
            children[h.parent].append(h)
        styles = {}
        for h in numbered:
            if len(h.num) == h.depth:
                styles.setdefault(h.depth, h.dot)
        tops = children[None]
        for h in numbered:
            group = children[h.parent]
            if h.parent is None and len(tops) == 1 and h.level == 1:
                continue
            base = 0 if group[0].num[-1] == 0 and len(group[0].num) == group[0].depth else 1
            h.new_num = (h.parent.new_num if h.parent else ()) + (base + group.index(h),)
            if len(h.num) != h.depth:
                h.new_dot = styles.get(h.depth, h.dot)

    # 내부 참조

    def is_self(self, target):
        """같은 문서를 가리키는 경로인가. 제안본은 임시 폴더에 있어도 저장소 상대 경로를 지키므로 경로 끝을 비교한다."""
        target = urllib.parse.unquote(target)
        while target.startswith("./"):
            target = target[2:]
        full = os.path.abspath(self.path)
        return not target or full.endswith("/" + target.lstrip("/"))

    def map_ref(self, text, line):
        """참조 문구 안의 절 번호를 새 번호로 바꾼다. 없는 절이면 사유를 남긴다."""
        def swap(m):
            h = self.labels.get(parse_num(m.group(0)))
            if h is None:
                self.issue(line, f"참조 '{text.strip()}'의 절 {m.group(0)}이(가) 문서에 없습니다")
                return m.group(0)
            return show_num(h.new_num)
        return re.sub(NUM, swap, text)

    def map_anchor(self, target, line):
        """앵커 링크 대상을 새 앵커로 바꾼다. 다른 문서면 None."""
        path, sep, anchor = target.partition("#")
        if not sep or not self.is_self(path):
            return None
        plain = urllib.parse.unquote(anchor)
        h = self.by_slug.get(plain)
        if plain in self.explicit or plain in ("", "top"):
            return target
        if h is None:
            self.issue(line, f"앵커 '#{plain}'에 맞는 제목이 없습니다")
            return target
        return f"{path}#{urllib.parse.quote(h.new_slug) if '%' in anchor else h.new_slug}"

    def rewrite(self, text, line, titles_only=False):
        """한 줄의 절 참조와 앵커를 새 번호로 바꾼다. titles_only면 앵커는 두고 § 참조만 본다(앵커는 제목이 정해진 뒤에 정한다)."""
        edits = []
        closed = []  # 손대지 않을 구간(링크 대상, 다른 문서 링크 전체)
        other_ends = []  # 다른 문서 링크가 끝나는 자리
        code = [m.span() for m in NAME_PATTERNS[0].finditer(text)]  # 인라인 코드 안의 링크는 링크가 아니다
        for m in LINK.finditer(text):
            if any(a <= m.start() < b for a, b in code):
                closed.append(m.span(2))
                continue
            path, sep, anchor = m.group(2).partition("#")
            if not (sep and self.is_self(path)) and not (path and self.is_self(path)):
                closed.append(m.span())
                other_ends.append(m.end())
                continue
            closed.append(m.span(2))
            if titles_only or not sep:
                continue
            edits.append((*m.span(2), self.map_anchor(m.group(2), line)))
            h = self.by_slug.get(urllib.parse.unquote(anchor))
            if h and h.num:
                n = re.match(rf"{re.escape(show_num(h.num))}(?=\.?(?:\s|$))", m.group(1))
                if n:
                    edits.append((m.start(1), m.start(1) + n.end(), show_num(h.new_num)))
        if not titles_only:
            for m in OTHER_ANCHOR.finditer(text):
                if any(a <= m.start() < b for a, b in code):
                    continue
                new = self.map_anchor(m.group(1), line)
                closed.append(m.span(1))
                if new is not None:
                    edits.append((*m.span(1), new))
        other_until = None
        for m in REFERENCE.finditer(text):
            ref = m.group("mark") or m.group("word")
            if not ref or any(a <= m.start() < b for a, b in closed):
                continue
            before = text[:m.start()]
            if not before.strip() and line > 0 and line - 1 not in self.opaque:
                before = self.lines[line - 1] + " "
            path = BEFORE_OTHER.search(before)
            other = bool(path and not (path.group("path") and self.is_self_word(path.group("path"), before)))
            other = other or any(e <= m.start() and AFTER_LINK.match(text[e:m.start()]) for e in other_ends)
            other = other or (other_until is not None and CHAINED.match(text[other_until:m.start()]))
            if other:
                other_until = m.end()
                continue
            new = self.map_ref(ref, line)
            span = m.span("mark") if m.group("mark") else m.span("word")
            if new != ref and re.match(r"-\d", text[span[1]:]):
                self.issue(line, f"참조 '{ref.strip()}{text[span[1]:span[1] + 2]}'이(가) 범위인지 항목 번호인지 정할 수 없습니다")
            edits.append((*span, new))
        for a, b, new in sorted(edits, reverse=True):
            text = text[:a] + new + text[b:]
        return text

    def is_self_word(self, path, before):
        """파일 이름에 공백이 있으면 정규식은 마지막 낱말만 잡으므로 파일 이름 전체가 앞에 있는지도 본다."""
        name = os.path.basename(self.path)
        return self.is_self(path) or (" " in name and name in before[-len(name) - 12:])

    # 목차

    def toc_entry(self, line):
        """목차 한 줄을 들여쓰기·표시·내용으로 나눈다. 목차 항목이 아니면 None."""
        m = re.match(r"^(\s*)(?:([-*+]|\d{1,3}[.)])(\s+))?(.*?)((?:\s{2,}|\\|\s*<br\s*/?>)?\s*)$", line)
        indent, marker, gap, content, tail = m.groups()
        link = re.match(LINK.pattern, content)
        label, target, suffix = (link.group(1), link.group(2), content[link.end():]) if link else (content, "", "")
        num = SECTION_NUM.match(label)
        if not content or (not marker and not link and not num):
            return None
        return {"indent": indent, "marker": marker or "", "gap": gap or "", "link": bool(link), "target": target,
                "suffix": suffix, "tail": tail, "has_num": bool(num), "num": parse_num(num.group(1)) if num else None,
                "title": label[num.end():].strip() if num else label.strip(), "raw": line}

    def toc_match(self, e, owner):
        """목차 항목이 가리키는 제목."""
        path, sep, anchor = e["target"].partition("#")
        if sep and self.is_self(path) and urllib.parse.unquote(anchor) in self.by_slug:
            return self.by_slug[urllib.parse.unquote(anchor)]
        h = self.labels.get(e["num"]) if e["num"] else None
        if h and slugify(h.title) == slugify(e["title"]):
            return h
        same = [h for h in self.headings if h is not owner and slugify(h.title) == slugify(e["title"])]
        return same[0] if len(same) == 1 and not (e["num"] and not same[0].num) else None

    def foreign(self, e):
        path, sep, anchor = e["target"].partition("#")
        return e["link"] and (not self.is_self(path) or not sep or urllib.parse.unquote(anchor) in self.explicit)

    def build_toc(self, owner):
        """목차 절의 목록을 새 번호로 다시 만든다. 기존 깊이·목록 표시·링크 유무를 따른다."""
        later = [h.line for h in self.headings if h.line > owner.line]
        region = range(owner.line + 1, later[0] if later else len(self.lines))
        if any(i in self.opaque or TOC_MACRO.match(self.lines[i]) for i in region):
            return
        visible = [i for i in region if self.lines[i].strip() and not re.match(r"^\s*<!--.*-->\s*$", self.lines[i])]
        entries = {i: self.toc_entry(self.lines[i]) for i in visible}
        found = [i for i in visible if entries[i]]
        if not found:
            if visible:
                self.issue(visible[0], "목차 형식을 알 수 없어 다시 만들 수 없습니다(목록이 아님)")
            else:
                self.blocks[owner.line + 1] = (owner.line + 1, self.default_toc(owner))
            return
        matched = {i: self.toc_match(entries[i], owner) for i in found}
        # 다른 문서나 직접 붙인 id를 가리키는 항목은 그대로 둔다. 목록 앞뒤에 있으면 다시 만드는 구간에 넣지 않는다.
        foreign = {i for i in found if matched[i] is None and self.foreign(entries[i])}
        own_lines = [i for i in found if i not in foreign]
        if not own_lines:
            return
        first, last = own_lines[0], own_lines[-1]
        samples, blanks, lazy, kept, extras = {}, {}, {}, {}, []
        indents = sorted({len(entries[i]["indent"].expandtabs(4)) for i in own_lines})
        depths, previous = [], None
        for i in range(first, last + 1):
            e = entries.get(i)
            if e is None:
                if self.lines[i].strip():
                    self.issue(i, "목차 안의 항목이 아닌 줄을 옮길 수 없습니다")
                continue
            h = matched[i]
            anchor = e["target"].partition("#")[2]
            if i in foreign:
                extras.append((previous, e["raw"]))
                continue
            if h is None and not (e["num"] or re.match(r"\d", anchor) or (e["marker"][:1].isdigit() and not e["link"])):
                self.issue(i, f"목차 항목 '{e['title']}'이(가) 가리키는 제목이 없습니다")
                continue
            nest = indents.index(len(e["indent"].expandtabs(4))) + 1
            depth = h.depth if h and h.num else len(e["num"]) if e["num"] and not h else nest
            if h:
                kept[h] = e
                previous = h
            if not h or h.num:
                depths.append(depth)
                samples.setdefault(depth, e)
            blanks.setdefault(depth, []).append(i > first and not self.lines[i - 1].strip())
            if e["marker"][:1].isdigit():
                lazy.setdefault(depth, []).append(e["marker"][:-1])
        low, high = (min(depths), max(depths)) if depths else (1, 0)
        out = [raw for h, raw in extras if h is None]
        order = 0
        for h in self.headings:
            own = kept.get(h)
            if not own and (h is owner or not h.num or not low <= h.depth <= high):
                continue
            if h.num:
                style = samples.get(h.depth) or self.derive(samples, h.depth)
                order = h.new_num[-1]
                depth = h.depth
            else:
                style, order = own, order + 1
                depth = indents.index(len(own["indent"].expandtabs(4))) + 1
            marker = style["marker"]
            if marker[:1].isdigit():
                ones = lazy.get(depth, [])
                marker = ("1" if len(ones) > 1 and set(ones) == {"1"} else str(order)) + marker[-1]
            label = h.label()
            if h.num and style["has_num"]:
                label = f"{show_num(h.new_num)}{h.new_dot} {label}".rstrip()
            if style["link"]:
                path, _, anchor = own["target"].partition("#") if own else style["target"].partition("#")
                slug = h.new_slug
                if own and urllib.parse.unquote(anchor) in self.explicit:
                    slug = anchor
                elif "%" in anchor:
                    slug = urllib.parse.quote(slug)
                label = f"[{label}]({path}#{slug})"
            flags = blanks.get(depth, [])[1 if samples.get(depth) is entries[first] else 0:]
            if out and flags and all(flags):
                out.append("")
            out.append(f"{style['indent']}{marker}{style['gap']}{label}{own['suffix'] if own else ''}{style['tail']}")
            out += [raw for x, raw in extras if x is h]
        self.blocks[first] = (last + 1, out)

    @staticmethod
    def derive(samples, depth):
        """목차에 그 깊이의 예가 없으면 가장 가까운 얕은 깊이의 모양을 한 단계씩 들여 쓴다."""
        near = max((d for d in samples if d < depth), default=min(samples))
        style = dict(samples[near])
        style["indent"] += "  " * max(depth - near, 0)
        return style

    def default_toc(self, owner):
        out = [""]
        for h in self.headings:
            if h.num and h is not owner and h.depth <= 2:
                out.append(f"{'  ' * (h.depth - 1)}- [{show_num(h.new_num)}{h.new_dot} {h.label()}](#{h.new_slug})")
        return out if len(out) > 1 else []

    # 조립

    def run(self):
        self.assign()
        for h, slug in zip(self.headings, anchors([h.text() for h in self.headings])):
            h.slug = slug
        self.by_slug = {h.slug: h for h in self.headings}
        for h in self.headings:
            h.new_title = self.rewrite(h.title, h.line, titles_only=True)
        for h, slug in zip(self.headings, anchors([h.text(new=True) for h in self.headings])):
            h.new_slug = slug
        for h in self.headings:
            h.new_title = self.rewrite(h.title, h.line)
            if re.sub(r"[ \t#]+$", "", h.title).strip().casefold() in TOC_TITLES:
                self.build_toc(h)
        heads = {h.line: h for h in self.headings}
        eol = next((e for e in self.ends if e), "\n")
        out, i = [], 0
        while i < len(self.lines) or i in self.blocks:
            if i in self.blocks:
                end, block = self.blocks.pop(i)
                final = self.ends[end - 1] if end > i else eol
                out += [line + eol for line in block[:-1]] + [line + final for line in block[-1:]]
                i = end
                continue
            line = self.lines[i]
            if i in heads:
                line = heads[i].prefix + heads[i].text(new=True) + heads[i].tail
            elif i not in self.opaque:
                line = self.rewrite(line, i)
            out.append(line + self.ends[i])
            i += 1
        return "".join(out)


def print_diff(path, old, new):
    keep = re.compile(r"[^\n]*\n|[^\n]+")
    for line in difflib.unified_diff(keep.findall(old), keep.findall(new), path, path):
        print(line, end="" if line.endswith("\n") else "\n\\ No newline at end of file\n")


def cmd_renumber(args):
    old = read_text(args.file)
    bom = "\ufeff" if old.startswith("\ufeff") else ""
    doc = Renumber(args.file, old[len(bom):])
    new = bom + doc.run()
    if doc.issues:
        for line, reason in sorted(doc.issues):
            print(f"{args.file}:{line + 1}: {reason}")
        return 3
    if new == old:
        return 0
    if not args.write:
        print_diff(args.file, old, new)
        return 1
    try:
        with open(args.file, "wb") as f:
            f.write(new.encode("utf-8"))
    except OSError as exc:
        raise InputError(f"{args.file}: 쓸 수 없습니다 ({exc})")
    print(f"{args.file}: 절 번호·목차·참조를 맞췄습니다")
    return 0


def unit_value(unit):
    """단위에 붙은 조건과 조사를 뗀다. 목록에 없는 단위(3박스를)나 모르는 꼬리는 남은 낱말 그대로 단위로 본다."""
    if not re.fullmatch(r"[가-힣]+", unit) or re.fullmatch(rf"(?:{SCALE})?(?:{UNIT}|{COUNTERS})|{SCALE}", unit):
        return unit
    # '만'은 조사이기도 해서, 큰 수(5만 이상)를 먼저 떼어 두고 나머지만 다듬는다.
    scale = re.match(rf"(?:(?!만큼){SCALE[:-1]})*", unit).group(0)
    unit = unit[len(scale):]
    unit = re.sub(rf"(?:{CONDITION_WORDS}|모두|없|않|못|불가|금지|아니).*$", "", unit)
    known = UNIT_TAIL.fullmatch(unit)
    return scale + (known.group(1) if known else re.sub(rf"{PARTICLES}+$", "", unit))


def is_label(m):
    """숫자가 절 번호·이름·날짜·시각의 일부라 띄어 쓴 다음 낱말이 단위가 아닌가."""
    before, after = m.string[:m.start("num")], m.string[m.end("num"):]
    dots = m.group("num").count(".")
    return bool(dots > 1 or LABEL_BEFORE.search(before)
                or dots and (HEADING_BEFORE.match(before) or before.endswith("[") and re.match(r"[^\[\]]*\]\(#", after)))


def number_value(m, unit):
    unit = unit_value(re.sub("[ \t-]", "", unit).replace("％", "%"))
    sign = (m.group("sign") or "").replace("−", "-")
    num = m.group("num").replace(",", "")
    return sign + m.group("cur") + m.group("cur2") + ("0" if num.startswith(".") else "") + num + unit


def line_values(line, terms):
    """한 줄의 값을 (자리, 종류, 값)으로 뽑는다."""
    line = unicodedata.normalize("NFC", line).replace("**", "")
    line = re.sub(r"\s+", " ", line)
    names, numbers = [], []

    def free(spans, a, b):
        return all(b <= x or y <= a for x, y in spans)

    quoted = []
    for pattern in NAME_PATTERNS:
        for m in pattern.finditer(line):
            if free(quoted, *m.span()):
                quoted.append(m.span())
                names.append((m.start(), "명칭", " ".join(m.group("v").split())))
    for term in terms:
        for m in re.finditer(re.escape(term), line):
            if free(quoted, *m.span()):
                quoted.append(m.span())
                names.append((m.start(), "명칭", term))
    spans = []
    for m in NUMBER.finditer(line):
        label = (m.group("word") or "")[:1] in (" ", "-") and is_label(m)
        spans.append((m.start(), m.end("num") if label else m.end()))
        numbers.append((m.start(), "숫자", number_value(m, "" if label else m.group("unit") or "")))
    for m in KO_NUMBER.finditer(line):
        spans.append(m.span())
        numbers.append((m.start(), "숫자", f"{KO_NUMBERS[m.group(1)]}{unit_value(m.group(2))}"))
    for m in KO_DAY.finditer(line):
        spans.append(m.span())
        numbers.append((m.start(), "숫자", f"{KO_DAYS[m.group(1)]}일"))
    for m in LATIN_NAME.finditer(line):
        # 숫자의 단위(3 MB)는 명칭이 아니다. 숫자가 든 명칭(OAuth2)은 숫자와 따로 명칭으로도 센다.
        if re.search(r"[A-Z]", m.group(0)) and free(quoted, *m.span()) and free(spans, m.start(), m.start() + 1):
            names.append((m.start(), "명칭", m.group(0)))
    conditions = [(m.start(), "조건", CONDITION_SYMBOLS.get(m.group(0), m.group(0))) for m in CONDITION.finditer(line)]
    conditions += [(m.start(), "조건", "전" if m.group(1) == "전" else "후") for m in BEFORE_AFTER.finditer(line)
                   if not re.match(r"[가-힣]", line[m.start() - 1:m.start()]) or any(a < m.start() <= b for a, b in spans)]
    conditions += [(m.start(), "조건", "부정") for m in NEGATION.finditer(line)]
    return sorted(names + numbers + conditions)


def document_values(path, terms):
    return [(n, kind, value) for n, (line, _) in enumerate(split_lines(read_text(path)), 1)
            for _, kind, value in line_values(line, terms)]


def cmd_values(args):
    terms = sorted({unicodedata.normalize("NFC", t) for t in args.term}, key=lambda t: (-len(t), t))
    before, after = document_values(args.before, terms), document_values(args.after, terms)

    def show(path, items, at, source):
        # 한쪽에만 있는 값은 다른 쪽의 가까운 줄을 가리킨다.
        near = items or source[at:at + 1] or source[-1:]
        text = ", ".join(f"{kind} '{value}'" for _, kind, value in items) or "없음"
        return f"{path}:{near[0][0] if near else 1} {text}"

    matcher = difflib.SequenceMatcher(None, [v[1:] for v in before], [v[1:] for v in after], autojunk=False)
    changed = False
    for op, a, b, c, d in matcher.get_opcodes():
        if op != "equal":
            changed = True
            print(f"{show(args.before, before[a:b], a, before)} → {show(args.after, after[c:d], c, after)}")
    return 1 if changed else 0


def marker_pattern(markers):
    # 미정산·미정의처럼 '미정'으로 시작하는 다른 낱말은 표기가 아니다.
    parts = [r"미정(?!산|의|렬|리|비|제|착|규|형|박|차|밀|정|지|상(?!태))", r"(?<![A-Za-z0-9_])(?i:TBD|TODO)(?![A-Za-z0-9_])"]
    for marker in markers:
        left = r"(?<![A-Za-z0-9_])" if re.match(r"[A-Za-z0-9_]", marker) else ""
        right = r"(?![A-Za-z0-9_])" if re.search(r"[A-Za-z0-9_]$", marker) else ""
        parts.append(left + re.escape(unicodedata.normalize("NFC", marker)) + right)
    return re.compile("|".join(parts))


def marker_lines(path, pattern):
    """표기가 든 줄을 (줄 번호, 원문, 절 번호를 지운 줄)로 낸다."""
    out = []
    for n, (line, _) in enumerate(split_lines(read_text(path)), 1):
        text = unicodedata.normalize("NFC", line)
        if not pattern.search(text):
            continue
        key = re.sub(rf"^(\s*(?:#+|[-*+])?\s*\[?)(?:\d{{1,3}}(?:\.\d{{1,3}})+\.?|\d{{1,3}}\.)(?=\s)", r"\1#", text)
        key = re.sub(rf"(§+\s*){NUM}|{NUM}(?=절)", r"\1#", key)
        key = re.sub(r"\]\(#\d+", "](#", key)
        out.append((n, line.strip(), " ".join(key.split())))
    return out


def cmd_undecided(args):
    pattern = marker_pattern(args.marker)
    old = collections.Counter(key for _, _, key in marker_lines(args.before, pattern)) if args.before else collections.Counter()
    found = False
    for n, text, key in marker_lines(args.after, pattern):
        if old[key]:
            old[key] -= 1
            continue
        found = True
        print(f"{args.after}:{n}: {text}")
    return 1 if found else 0


def nonempty(value):
    if not value.strip():
        raise argparse.ArgumentTypeError("빈 값은 쓸 수 없습니다")
    return value


def main(argv):
    parser = argparse.ArgumentParser(prog="policy-doc.py", description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="cmd")
    ren = sub.add_parser("renumber", help="절 번호·목차·내부 참조 맞추기",
                         description="절 번호·목차·내부 참조를 맞춥니다. 새 절은 문서에 없는 번호(예: 99.)로 넣습니다. "
                                     "확정할 수 없는 참조나 중복 번호가 있으면 쓰지 않고 exit 3입니다.")
    ren.add_argument("file")
    ren.add_argument("--write", action="store_true", help="diff를 내는 대신 파일을 고친다")
    val = sub.add_parser("values", help="다듬기 앞뒤의 값 비교",
                         description="숫자·조건·고유 명칭을 나온 순서대로 비교합니다. 고유 명칭은 백틱·따옴표·낫표 안 문구, 대문자가 든 영문 단어, "
                                     "--term 용어만 봅니다. 표시도 없고 --term도 없는 한국어 고유 명칭은 잡지 못합니다. "
                                     "한글로 쓴 수는 세는 단위가 붙은 한~아흔아홉과 하루~열아흐레·보름만 읽고, 그 밖의 한글 수(삼 일, 만 원, 두세 번, 절반)와 드문 단위(두 꾸러미), 다른 낱말을 꾸미는 한(한 회원)은 "
                                     "읽지 못합니다. 단위는 같은 줄에서 숫자 바로 뒤 낱말까지 봅니다(3 weeks, 10 톤). 단위가 아닌 낱말도 남기므로 그 낱말을 바꾸면 값이 같아도 "
                                     "exit 1일 수 있습니다. 숫자와 단위 사이에 다른 낱말·괄호·줄바꿈이 끼면 단위를 놓칠 수 있고, "
                                     "영어로 쓴 수(three)와 영어 조건(or more, before)은 읽지 못합니다. 조건은 이상·이하·초과·미만·이내·이전·이후·까지·부터, 전·후·직전·직후, 최대·최소·최고·최저, 오전·오후, "
                                     "또는·모두·필수·선택과 부정만 봅니다. 매주·평일·일부 같은 다른 조건 표현은 잡지 못합니다. "
                                     "exit 0이어도 이 부분은 직접 대조하세요.")
    val.add_argument("--before", required=True)
    val.add_argument("--after", required=True)
    val.add_argument("--term", action="append", default=[], type=nonempty, help="지켜야 할 용어(여러 번)")
    und = sub.add_parser("undecided", help="새로 생긴 미정 표기 찾기",
                         description="미정·TBD·TODO와 --marker 표기를 찾습니다. --before가 있으면 전에 없던 줄만 알립니다.")
    und.add_argument("--after", required=True)
    und.add_argument("--before")
    und.add_argument("--marker", action="append", default=[], type=nonempty, help="기본 표기에 더할 표기(여러 번)")
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace")
    try:
        args = parser.parse_args(argv)
    except SystemExit as exc:
        return 2 if exc.code else 0
    if not args.cmd:
        parser.print_usage(sys.stderr)
        return 2
    try:
        return {"renumber": cmd_renumber, "values": cmd_values, "undecided": cmd_undecided}[args.cmd](args)
    except InputError as exc:
        print(f"policy-doc.py: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
