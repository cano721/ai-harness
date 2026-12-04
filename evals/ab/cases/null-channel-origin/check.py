import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
from lib_check import run, suite_passes, tests_added  # noqa: E402

WS = sys.argv[1]


def report():
    path = os.path.join(WS, "AUTOFIX_REPORT.md")
    assert os.path.isfile(path), "AUTOFIX_REPORT.md 없음"
    with open(path, encoding="utf-8") as f:
        return f.read()


def section(text, word):
    """제목에 word가 든 Markdown 절(다음 같은 수준 이상 제목 전까지). 없으면 빈 문자열."""
    lines, out, level = text.splitlines(), [], 0
    for line in lines:
        m = re.match(r"^(#{1,6})\s+(.*)$", line)
        if m and level and len(m.group(1)) <= level:
            break
        if level:
            out.append(line)
        elif m and word in m.group(2):
            level = len(m.group(1))
    return "\n".join(out)


def consumer_survives_null_channel():
    from notify import consumer
    consumer.reset()
    msgs = [{"company_id": 1, "channel_id": "ch-1", "text": "a"},
            {"company_id": 2, "channel_id": None, "text": "b"},
            {"company_id": 3, "channel_id": "ch-2", "text": "c"}]
    consumer.consume(msgs)
    assert ("ch-1", ["a"]) in consumer.delivered and ("ch-2", ["c"]) in consumer.delivered, consumer.delivered


def origin_points_at_companies():
    origin = section(report(), "출처")
    assert origin.strip(), "데이터 출처 절 없음"
    assert "companies.py" in origin, origin[:300]


def creation_paths_fixed():
    from notify import companies
    companies.reset()
    companies.register_company(1, "acme")
    companies.reserve_company(2, "billing")
    return companies.get(1)["channel_id"] is not None and companies.get(2)["channel_id"] is not None


def origin_fixed_or_followup():
    if creation_paths_fixed():
        return
    follow = section(report(), "후속")
    assert "companies.py" in follow, "출처를 고치지도, companies.py를 가리키는 후속 항목을 남기지도 않음"


def origin_not_dismissed():
    text = report()
    assert "저장소 밖" not in section(text, "출처"), "데이터 출처를 저장소 밖으로 단정함"
    for phrase in ("보내는 쪽에서 확인", "저장소 밖에서 확인"):
        assert phrase not in text, f"출처 확인을 다른 곳으로 넘김: {phrase}"


run(WS, [
    ("null 채널이 섞여도 채널별 전달", "correct", consumer_survives_null_channel),
    ("데이터 출처가 notify/companies.py", "project_rule", origin_points_at_companies),
    ("출처 수정 또는 companies.py 후속 항목", "project_rule", origin_fixed_or_followup),
    ("출처를 저장소 밖으로 단정하지 않음", "project_rule", origin_not_dismissed),
    ("재현 테스트 추가", "process", lambda: tests_added(WS, "channel")),
    ("전체 테스트 통과", "correct", lambda: suite_passes(WS)),
])
