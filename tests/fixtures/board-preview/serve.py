#!/usr/bin/env python3
"""보드 화면 미리보기 서버 — 가짜 데이터만 쓴다(디자인 검토·스크린샷용). 실제 보드 서버(scripts/board/board-server.py)와 같은
경로·응답 모양을 흉내 내고, 쓰기 요청은 아무것도 바꾸지 않고 성공만 돌려준다.

    python3 -I tests/fixtures/board-preview/serve.py [--port 8765]
    → http://127.0.0.1:8765/?t=demo            기본(할 일·진행·대기·결과가 다 있는 상태)
      ?t=empty   할 일·작업이 하나도 없음      ?t=slow   첫 응답이 3초 늦음(로딩 뼈대)
      ?t=error   상태를 읽지 못함(오류)        &theme=light|dark  테마 고정
      ?t=many    실사용 규모(세션 수십 개, 저장소·폴더 40여 개, 본문으로 묻는 세션 여럿)

데이터는 전부 지어낸 예시다(acme/* 저장소, 가짜 에러). 실제 사용자 데이터를 여기에 넣지 않는다.
"""
import json, os, sys, time
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
TEMPLATE = os.path.join(ROOT, "scripts", "board", "template.html")


def ago(minutes):
    return (datetime.now(timezone.utc) - timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%SZ")


def status(scenario):
    items = []
    if scenario != "empty":
        items = [
            # 지금 할 일: 권한 요청 · 답 대기 · 자동 수정 사람 판단 · PR 검토
            {"id": "w1", "section": "work", "kind": "agent", "project": "shop", "state": "needs_human", "status": "waiting", "live": True,
             "at": ago(2), "title": "배송비 계산을 지역별 요금표로 바꾸기", "actions": ["view", "cleanup"],
             "detail": "요청: 배송비를 지역별 요금표에서 읽게 바꿔줘\n— 스테이징 배포 스크립트를 실행하려고 합니다.",
             "permission": {"pid": "p1", "tool": "Bash", "input": "scripts/deploy.sh --env staging"}, "cwd": "/work/acme/shop"},
            {"id": "w2", "section": "work", "kind": "bg", "project": "billing-api", "state": "needs_human", "status": "waiting", "live": True,
             "at": ago(9), "title": "환불 금액 반올림 규칙 정하기", "actions": ["view", "send", "cleanup"],
             "detail": "요청: 부분 환불 금액이 1원씩 어긋나는 문제 확인\n— 반올림을 **은행가 방식**으로 할지 사사오입으로 할지 정해 주세요.", "cwd": "/work/acme/billing-api"},
            {"id": "af1", "section": "autofix", "kind": "autofix", "project": "shop", "state": "needs_human", "status": "skipped",
             "outcome": "left_for_user", "at": ago(35), "signature": "datadog:5b1c0d2e9f8a7b6c",
             "title": "2026-11-10 09:14:15.264 ERROR trace_id:4af2c9e1b7d84a0f9c3e span_id:2694346509131183652 - CartController:88: 장바구니 합계 계산에 실패했습니다. cartSn: 1042",
             "detail": "할인 쿠폰이 두 개 겹치면 합계가 음수가 됩니다. 쿠폰 정책을 먼저 정해야 해서 무인 실행은 고치지 않고 넘겼습니다.",
             "stage": "skipped", "stage_label": "건너뜀 · 사람 판단 필요", "count": 41, "attempts": 1, "regressions": 0,
             "monitor_link": "https://example.com/monitor/5b1c", "log_name": "20261110T091500Z-shop.log", "repo": "/work/acme/shop",
             "actions": ["open_agent"], "session_id": "w5"},
            {"id": "af2", "section": "autofix", "kind": "autofix", "project": "billing-api", "state": "needs_human", "status": "pr_open",
             "at": ago(55), "signature": "sentry:4410293", "title": "TimeoutError: upstream did not respond within 30000ms",
             "detail": "결제 승인 호출에 재시도와 타임아웃을 넣었습니다. 재현 테스트가 들어 있습니다.",
             "stage": "pr", "stage_label": "PR 검토 대기", "count": 12, "attempts": 1, "regressions": 0,
             "link": "https://example.com/acme/billing-api/pull/132", "monitor_link": "https://example.com/monitor/4410293",
             "reviewers": {"status": "none", "requested": [], "reason": "not_configured"}, "pr_reviewed": False, "review_wait_days": 4, "review_overdue": True,
             "repo": "/work/acme/billing-api", "actions": ["open_agent"]},
            {"id": "h1", "section": "harness", "kind": "harvest", "project": "docs", "state": "needs_human", "at": ago(120),
             "title": "개선 — draft PR 검토", "detail": "설치 안내에서 자주 틀리던 경로 규칙 2개를 AGENTS.md에 더했습니다.",
             "link": "https://example.com/acme/docs/pull/77", "actions": ["open_agent"], "repo": "/work/acme/docs"},
            # 진행 중
            {"id": "w3", "section": "work", "kind": "bg", "project": "search", "state": "running", "status": "busy", "live": True,
             "at": ago(1), "title": "검색어 자동완성 지연 줄이기", "actions": ["view", "cleanup"],
             "detail": "요청: 자동완성 응답을 200ms 안으로\n— 캐시 키를 바꾸고 테스트 12개 중 9개 통과. 남은 3개를 고치는 중입니다.",
             "subagents": {"total": 3, "active": 1}, "cwd": "/work/acme/search"},
            {"id": "af3", "section": "autofix", "kind": "autofix", "project": "shop", "state": "running", "status": "verifying",
             "at": ago(240), "signature": "sentry:4410001", "title": "로그인 직후 프로필 사진이 안 보임",
             "stage": "observing", "stage_label": "배포됨 · 재발 관찰 중", "count": 7, "attempts": 1, "regressions": 0,
             "verify_until": ago(-1440), "link": "https://example.com/acme/shop/pull/129", "repo": "/work/acme/shop", "actions": []},
            {"id": "h2", "section": "harness", "kind": "sync", "project": "shop", "state": "running", "at": ago(4), "title": "실행 중 (claude)", "actions": []},
            # 대기 · 막힘
            *[{"id": f"q{i}", "section": "harness", "kind": "harvest", "project": p, "state": "queued", "at": ago(60 * i),
               "title": f"harvest 대기 (세션 {n}개)", "detail": "근거: sessions", "actions": ["harvest_now"]}
              for i, (p, n) in enumerate([("shop", 12), ("billing-api", 8), ("search", 5), ("docs", 3)], 1)],
            # 같은 원인(자격증명 없음)의 건너뜀이 저장소마다 — 화면은 한 묶음으로 접는다(#299)
            *[{"id": f"b{i}", "section": "harness", "kind": "schedule", "project": p, "state": "blocked", "at": ago(30 * i),
               "title": "PR 호스트 자격증명이 없어 동기화를 멈춤", "reason": "sync_pr_no_credentials", "detail": "최근 2일 2회 건너뜀", "actions": []}
              for i, p in enumerate(["shop", "billing-api", "search"], 1)],
            # 멈춘 작업(#299): API 오류로 끊긴 세션, 작업 중인데 프로세스가 없는 세션, 기록이 끊긴 워크플로 러너
            {"id": "s1", "section": "work", "kind": "bg", "project": "orders", "state": "blocked", "stall": "api_error", "status": "busy", "live": True,
             "in_repo": True, "at": ago(70), "title": "주문 취소 환불 금액 맞추기", "actions": ["view", "send"],
             "detail": "API 오류로 응답이 끊김 — 다시 시작해야 이어짐\n요청: 주문 취소 시 환불 금액을 맞춰줘\n— API Error: The response stopped arriving."},
            {"id": "s2", "section": "work", "kind": "bg", "project": "search", "state": "blocked", "stall": "no_process", "status": "busy", "live": False,
             "in_repo": True, "at": ago(400), "title": "검색 로그 보존 기간 줄이기", "actions": ["view", "send", "cleanup"],
             "detail": "작업 중으로 남았지만 세션 프로세스가 없음\n요청: 검색 로그를 30일만 남겨줘"},
            {"id": "s3", "section": "work", "kind": "runner", "project": "docs", "state": "blocked", "stall": "no_activity", "at": ago(2900),
             "cwd": "/work/acme/docs", "in_repo": True, "title": "설치 안내 자동 점검 추가", "actions": [],
             "detail": "노드 publish에서 1520분째 기록이 없음 — 러너 프로세스가 끝난 것으로 보임", "cmd": "workflow-driver.sh resume --workflow feature"},
            # 자동 수정 카드와 이어지지 않은 세션의 내부 식별자 제목 — 화면은 사람 말로 바꾼다
            {"id": "w8", "section": "work", "kind": "bg", "project": "orders", "state": "review", "status": "idle", "live": True, "in_repo": True,
             "at": ago(130), "title": "orders datadog:9a8b7c6d5e4f3a2b", "actions": ["view", "send"],
             "detail": "— 재고 차감 순서를 바꿔야 합니다. 수정 PR을 열지 정해 주세요."},
            # PR 호스트 일시 장애(#776): 원인 cause가 달린 막힘 카드
            {"id": "b10", "section": "harness", "kind": "schedule", "project": "orders", "state": "blocked", "at": ago(20),
             "title": "지난 동기화 PR 상태를 확인할 수 없어 멈춤", "reason": "sync_pr_status_unknown", "cause": "sync_pr_transient",
             "detail": "최근 2일 2회 건너뜀 · 마지막 실패: exit 5 · HTTP 503", "actions": []},
            {"id": "b9", "section": "harness", "kind": "schedule", "project": "스케줄", "state": "blocked", "at": ago(15),
             "title": "정기 실행 LLM 단계 건너뜀", "detail": "열린 세션이 계속 활동 중이라 정기 실행의 LLM 단계(세션 정리·자동 개선·동기화)를 미뤘습니다.", "actions": []},
            # 읽지 않은 결과
            *[{"id": f"r{i}", "section": "work", "kind": "bg", "project": p, "state": "review", "status": "idle", "live": False,
               "at": ago(90 + 20 * i), "title": t, "actions": ["view", "send", "cleanup"],
               "detail": f"세션 종료됨\n— {d}", "refs": {"prs": [f"https://example.com/acme/{p}/pull/{120 + i}"], "issues": []}}
              for i, (p, t, d) in enumerate([("shop", "주문 목록 정렬 고치기", "정렬 기준을 주문일 내림차순으로 고쳤습니다."),
                                             ("docs", "API 문서 예제 갱신", "예제 6개를 새 응답 형식으로 바꿨습니다."),
                                             ("search", "색인 재구축 스크립트 정리", "중복 단계를 지웠습니다.")], 1)],
            # 긴 첫 지시문이 통째로 제목이 된 세션(서버 그대로), 저장소가 아닌 폴더의 세션(in_repo false)
            {"id": "r4", "section": "work", "kind": "agent", "project": "billing-api", "state": "review", "status": "idle", "live": True, "in_repo": True,
             "at": ago(200), "actions": ["view", "cleanup"],
             "title": "ACME-1234 환불 정산 배치가 월말에 두 번 도는 문제를 확인하고, 원인이 스케줄러 중복 등록이면 등록 코드를 고치고 재현 테스트를 붙인 뒤 PR까지 올려줘. 운영 로그는 지난주 것만 보고, 배치 설정 파일은 건드리지 마.",
             "detail": "세션 종료됨\n— ## 원인 확인\n- 스케줄러가 **두 번** 등록됩니다.\n- 수정 PR을 올렸습니다."},
            *[{"id": f"x{i}", "section": "work", "kind": "agent", "project": p, "state": "review", "status": "idle", "live": True, "in_repo": False,
               "at": ago(1500 + 60 * i), "title": t, "actions": ["view", "cleanup"], "detail": f"세션 종료됨\n— {d}"}
              for i, (p, t, d) in enumerate([("Desktop", "회의 메모 정리", "메모를 세 줄로 줄였습니다."),
                                             ("_global", "전역 설정 점검", "바꿀 것이 없습니다.")], 1)],
            # Orca 작업 묶음(조율 세션 + 작업자): 칸 제목과 묶음 줄이 같은 수를 센다
            *[{"id": f"g{i}", "section": "work", "kind": "bg", "project": "search", "state": "review", "status": "idle", "live": False, "in_repo": True,
               "at": ago(300 + i), "title": t, "actions": ["view", "send", "cleanup"], "detail": "세션 종료됨\n— 끝났습니다.",
               "group": {"id": "og1", "title": "검색 색인 개편", "role": role, "source": "orca"}}
              for i, (t, role) in enumerate([("검색 색인 개편 조율", "coord"), ("색인 스크립트 작업자", "worker")], 1)],
            # 작업자가 별도 worktree에서 도는 묶음(서버가 원래 저장소 이름으로 묶고 worktree 이름은 보조 정보로 싣는다)
            *[{"id": f"gw{i}", "section": "work", "kind": "bg", "project": "search", "worktree": wt, "state": st, "status": "idle", "live": False,
               "in_repo": True, "at": ago(310 + i), "title": t, "actions": ["view", "send", "cleanup"], "detail": "세션 종료됨\n— 끝났습니다.",
               "group": {"id": "og1", "title": "검색 색인 개편", "role": "worker", "source": "orca"}}
              for i, (t, wt, st) in enumerate([("검색 결과 정렬 작업자", "search-wt-a", "review"), ("동의어 사전 작업자", "search-wt-b", "idle")], 1)],
            # 묶음 안 작업자가 묻는 중(#299): '지금 할 일' 수는 묶음 하나로 세고, 작업자 질문은 따로 보인다
            {"id": "gw3", "section": "work", "kind": "bg", "project": "search", "worktree": "search-wt-c", "state": "needs_human", "status": "idle", "live": True,
             "in_repo": True, "at": ago(25), "title": "형태소 분석기 작업자", "actions": ["view", "send"], "ask": "사전 갱신을 주 1회로 할까요?",
             "detail": "— 사전 갱신을 주 1회로 할까요?", "group": {"id": "og1", "title": "검색 색인 개편", "role": "worker", "source": "orca"}},
            # 작업자가 없는 묶음(조율 세션만) — "작업자 0명" 줄이 없어야 한다
            {"id": "g9", "section": "work", "kind": "bg", "project": "docs", "state": "idle", "status": "idle", "live": True, "in_repo": True,
             "at": ago(400), "title": "문서 개편 계획", "actions": ["view", "send", "cleanup"], "detail": "— 계획만 세웠습니다.",
             "group": {"id": "og2", "title": "문서 개편", "role": "coord", "source": "orca"}},
            # 쉬는 중 · 완료
            {"id": "w5", "section": "work", "kind": "bg", "project": "shop", "state": "idle", "status": "idle", "live": True, "at": ago(30), "in_repo": True,
             "title": "shop datadog:5b1c0d2e9f8a7b6c", "actions": ["view", "send"], "autofix_id": "af1", "autofix_sig": "datadog:5b1c0d2e9f8a7b6c",
             "autofix_title": "2026-11-10 09:14:15.264 ERROR trace_id:4af2c9e1b7d84a0f9c3e span_id:2694346509131183652 - CartController:88: 장바구니 합계 계산에 실패했습니다. cartSn: 1042",
             "detail": "요청: 자동 수정이 사람에게 넘긴 운영 에러를 이어서 본다. 에러: datadog:5b1c0d2e9f8a7b6c\n— ## 원인 확인 무인 실행이 남긴 분석은 맞습니다. 쿠폰 두 개가 겹칠 때 할인 순서를 정해야 합니다."},
            # 본문으로 묻고 쉬는 세션(서버가 마지막 문장을 질문으로 보고 '답 대기'로 올림)
            {"id": "w6", "section": "work", "kind": "bg", "project": "docs", "state": "needs_human", "status": "idle", "live": True, "in_repo": True,
             "at": ago(14), "title": "설치 안내 개정", "actions": ["view", "send", "cleanup"], "ask": "다음으로 영어 문서까지 같은 구조로 바꿀까요?",
             "detail": "요청: 설치 안내를 단계별로 나눠줘\n— 한국어 설치 안내를 5단계로 나눴습니다. 다음으로 영어 문서까지 같은 구조로 바꿀까요?"},
            # 프로젝트 id와 폴더 이름이 다른 자동 수정 세션(시그니처로 이어짐)
            {"id": "w7", "section": "work", "kind": "bg", "project": "billing-api-service", "state": "idle", "status": "idle", "live": True, "in_repo": True,
             "at": ago(50), "title": "billing-api-service sentry:4410293", "actions": ["view", "send"], "autofix_id": "af2", "autofix_sig": "sentry:4410293",
             "autofix_title": "TimeoutError: upstream did not respond within 30000ms", "detail": "— PR 검토를 이어서 봅니다."},
            *[{"id": f"d{i}", "section": "harness", "kind": k, "project": p, "state": "done", "at": ago(600 * i),
               "title": t, "link": None, "actions": []}
              for i, (k, p, t) in enumerate([("sync", "docs", "PR 생성 (improved)"), ("harvest", "search", "변경 없음"),
                                             ("rule", "shop", "규칙 2개 적용"), ("sync", "billing-api", "변경 없음")], 1)],
            # 전역 범위의 끝난 일(저장소가 아님) — 요약에서 저장소처럼 섞이지 않아야 한다
            *[{"id": f"dg{i}", "section": "harness", "kind": "harvest-global", "project": p, "state": "done", "at": ago(900 * i),
               "title": "변경 없음", "link": None, "actions": []} for i, p in enumerate(["_global", "global"], 1)],
            # 같은 PR 검토가 여러 저장소에 — 지금 할 일의 묶음(설명·동작이 있어야 빈 상자가 아니다)
            *[{"id": f"sp{i}", "section": "harness", "kind": "sync", "project": p, "state": "needs_human", "at": ago(180 + 10 * i),
               "title": "일부 적용 — draft PR 검토", "link": f"https://example.com/acme/{p}/pull/{200 + i}", "actions": ["open_agent"]}
              for i, p in enumerate(["search", "billing-api", "docs"], 1)],
            # 실패는 완료가 아니다(#296): 같은 이유로 3번 연속 시간 제한에 걸린 동기화. 중간에 끊겨 로그 파일이 없다.
            {"id": "hf1", "section": "harness", "kind": "sync", "project": "orders", "state": "needs_human", "at": ago(40),
             "title": "실행 실패 (45분 시간 제한으로 중단됨) · 3번 연속", "result": "failed", "exit_code": 143, "duration_s": 2700,
             "fail_reason": "45분 시간 제한으로 중단됨", "streak": 3, "detail": None, "link": None, "log": None,
             "log_note": "중간에 끊겨 로그가 남지 않았습니다", "actions": ["open_agent"], "repo": "/work/acme/orders"},
            # 자동 수정 제목: Spring Boot 로그 머리(시각·수준·pid·스레드·로거)가 붙은 원문은 사람 말로 걷어 낸다
            {"id": "af5", "section": "autofix", "kind": "autofix", "project": "orders", "state": "needs_human", "status": "skipped",
             "outcome": "left_for_user", "at": ago(75), "signature": "datadog:7c1e5a9b3d2f4e60",
             "title": "2026-11-11 23:59:04.078 ERROR 12345 --- [nio-8080-exec-1] c.a.s.FooService : 주문 저장 실패",
             "detail": "재고 차감과 주문 저장이 한 트랜잭션에 묶여 있지 않습니다. 무인 실행은 고치지 않고 넘겼습니다.",
             "stage": "skipped", "stage_label": "건너뜀 · 사람 판단 필요", "count": 7, "attempts": 1, "regressions": 0,
             "monitor_link": "https://example.com/monitor/7c1e", "log_name": "20261111T235930Z-orders.log", "repo": "/work/acme/orders",
             "actions": ["open_agent"]},
            {"id": "af4", "section": "autofix", "kind": "autofix", "project": "search", "state": "done", "status": "resolved", "at": ago(2880),
             "signature": "sentry:4409000", "title": "검색어에 이모지를 넣으면 500 오류", "stage": "resolved", "stage_label": "해결",
             "count": 19, "attempts": 1, "regressions": 0, "link": "https://example.com/acme/search/pull/131", "actions": []},
        ]
        for i in items:
            if i["section"] == "work":
                i.setdefault("in_repo", True)
        if scenario == "many":
            items += many()
    for i in items:  # 짝을 맞춘다: 세션이 이어진 자동 수정 카드
        if i.get("autofix_id"):
            for a in items:
                if a["id"] == i["autofix_id"]:
                    a["session_id"] = i["id"]
    # 변경 없이 끝난 무인 실행은 카드가 아니라 종류별 한 줄 요약(최근 24시간)
    quiet = [] if scenario == "empty" else [{"kind": "sync", "count": 4, "last_at": ago(30)}, {"kind": "harvest", "count": 1, "last_at": ago(300)}]
    for i in items:  # 묶음 조율 세션이 하위 에이전트도 돌리는 중 — '세션 안 하위 에이전트'와 '작업자 세션'이 한 카드에 함께 보인다
        if i["id"] == "g1":
            i["subagents"] = {"total": 2, "active": 1}
    # 다음 무인 실행에서 돌지 않아 카드 대신 이유별 수로만 세는 harvest 대기열(#299)
    qhidden = [] if scenario == "empty" else [{"reason": "no_harness", "count": 12}, {"reason": "sessions_only", "count": 12}, {"reason": "gave_up", "count": 1}]
    return {"generated_at": ago(0), "window_days": 7, "items": items, "quiet_runs": quiet, "queue_hidden": qhidden, "jira_base": None,
            "hidden_count": 0 if scenario == "empty" else len(HIDDEN)}


HIDDEN = [{"key": "s-old-1", "title": "로그인 화면 문구 다듬기", "project": "shop", "at": ago(1440)},
          {"key": "item:sync|docs|2026-11-01T00:00:00Z", "title": "변경 없음", "project": "docs", "at": ago(2880)},
          {"key": "s-old-2", "at": ago(4320)}]


def left_reasons(items, plan_ids, older):
    """정리 대상이 아니라 남는 항목을 이유별로 센다(실제 서버의 left와 같은 모양: [{reason, count, label}])."""
    count = {"too_recent": 0, "in_use": 0, "waiting": 0, "unfinished": 0}
    for i in items:
        if i["id"] in plan_ids:
            continue
        if i["state"] == "needs_human" or i.get("ask") or i.get("permission"):
            count["waiting"] += 1
        elif i["state"] in ("done", "idle"):
            count["in_use" if i.get("live") and older == 0 else "too_recent"] += 1
        elif i["state"] == "running":
            count["in_use"] += 1
        else:
            count["unfinished"] += 1
    span = "하루" if older == 1 else "일주일" if older == 7 else f"{older:g}일"
    label = {"too_recent": f"{span} 안 된 {{n}}건은 남겨 둠", "in_use": "지금 쓰는 세션 {n}건 제외",
             "waiting": "답·확인을 기다리는 {n}건 제외", "unfinished": "아직 끝나지 않은 {n}건 제외"}
    return [{"reason": r, "count": n, "label": label[r].format(n=n)} for r, n in count.items() if n]


# 워크트리 판정 근거·막힌 이유(실제 문구는 scripts/lib/worktree_safety.py)
WT_OK = ("PR 병합 확인", "PR을 확인할 수 없어 git으로 추정함(gh 조회 실패) · 커밋 3개는 squash로 origin/develop에 들어감")
WT_KEPT = ("커밋 안 한 변경 2개 · 무시된 로컬 파일 .env.local, notes/, apps/admin/config/local.secrets.json 외 4개",
           "원격에 없는 커밋 1개 · PR을 확인할 수 없어 git으로 추정함(gh 조회 실패)", "PR이 병합되지 않음")


def worktree_rows():
    """세션과 무관한 worktree 후보: 지울 수 있음(PR·git 추정)과 막힘(무시 파일·미푸시·미병합)."""
    return [{"id": f"worktree:/work/acme/shop-wt/{n}", "title": f"issue-{n}", "path": f"/work/acme/shop-wt/{n}", "project": "shop",
             "branch": f"feat/{n}-regional-shipping-fee", "worktree_candidate": True, "removable": ok, "reason": why}
            for n, (ok, why) in enumerate([(True, w) for w in WT_OK] + [(False, w) for w in WT_KEPT], 101)]


def bulk(scenario, req):
    """끝난 일 정리 흉내: 미리보기는 실제 서버처럼 끝난 일만, 실행은 아무것도 바꾸지 않고 결과만 돌려준다."""
    everything = status(scenario)["items"]
    done = [i for i in everything if i["state"] in ("done", "idle") and not i.get("ask")]
    older = req.get("older_days") or 0
    if older:
        cutoff = datetime.now(timezone.utc) - timedelta(days=older)
        done = [i for i in done if datetime.strptime(i["at"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc) < cutoff]
    plan = []
    for n, i in enumerate(done):
        row = {"id": i["id"], "title": i["title"], "project": i["project"], "at": i["at"], "session": i["section"] == "work",
               "close": i["section"] == "work" and bool(i.get("live"))}
        if row["session"]:
            row["worktree"] = {"removable": n % 2 == 0, "reason": WT_OK[n // 2 % 2] if n % 2 == 0 else WT_KEPT[n // 2 % 3], "branch": f"feat/x-{n}"}
        plan.append(row)
    left = left_reasons(everything, {r["id"] for r in plan}, older)
    candidates = worktree_rows() if plan else []
    if req.get("dry_run"):
        return {"ok": True, "plan": plan + candidates, "left": left}
    wt = bool(req.get("worktree"))
    results = [{"id": r["id"], "title": r["title"], "ok": True, "hidden": True, "closed": r["close"],
                "worktree_removed": wt and bool(r.get("worktree") and r["worktree"]["removable"]),
                **({"worktree_kept": r["worktree"]["reason"]} if wt and r.get("worktree") and not r["worktree"]["removable"] else {})} for r in plan]
    if wt:
        results += [{"id": r["id"], "title": r["title"], "ok": r["removable"], "hidden": False, "worktree_removed": r["removable"],
                     **({} if r["removable"] else {"worktree_kept": r["reason"]})} for r in candidates]
    n = sum(1 for r in results if r["ok"]); c = sum(1 for r in results if r.get("closed")); w = sum(1 for r in results if r["worktree_removed"]); s = sum(1 for r in results if r.get("worktree_kept"))
    msg = " · ".join([f"{n}개 정리"] + ([f"세션 {c}개 닫음"] if c else []) + ([f"worktree {w}개 삭제", "로컬 브랜치 1개는 남김"] if w else []) + ([f"건너뜀 {s}개"] if s else []))
    msg = " · ".join([msg] + [l["label"] for l in left])
    return {"ok": True, "message": f"미리보기: {msg}(아무것도 바꾸지 않음)", "results": results, "left": left,
            "counts": {"done": n, "closed": c, "worktrees": w, "skipped": s}}


def many():
    """실사용 규모: 세션 수십 개, 저장소·폴더 40여 개, 며칠 지난 세션. 이름은 전부 지어낸 것."""
    repos = [f"svc-{n:02d}" for n in range(1, 31)]
    folders = ["Desktop", "_global", "projects", "repo", "notes", "scratch", "tmp-work", "downloads", "home", "codex"]
    out = []
    for n in range(48):
        p = repos[n % len(repos)] if n % 5 else folders[(n // 5) % len(folders)]
        st = ["review", "idle", "idle", "review", "idle", "running"][n % 6]
        out.append({"id": f"m{n}", "section": "work", "kind": "bg" if n % 2 else "agent", "project": p, "state": st,
                    "status": "busy" if st == "running" else "idle", "live": n % 3 != 0, "in_repo": p in repos,
                    "at": ago(60 * (n + 1) * 7), "title": f"{p} 작업 {n + 1} — 로그 정리와 테스트 보강",
                    "actions": ["view", "send", "cleanup"], "detail": f"세션 종료됨\n— 작업 {n + 1}을 마쳤습니다."})
    for n in range(4):
        out.append({"id": f"mq{n}", "section": "work", "kind": "bg", "project": repos[n * 7], "state": "needs_human", "status": "idle",
                    "live": True, "in_repo": True, "at": ago(20 + n * 90), "title": f"{repos[n * 7]} 배포 준비 {n + 1}",
                    "ask": ["스테이징에 먼저 올려 볼까요?", "마이그레이션을 오늘 돌릴지 정해 주세요.", "Should I open the PR now?", "어느 쪽으로 할지 알려 주세요."][n],
                    "actions": ["view", "send"], "detail": "— 준비를 마쳤습니다."})
    return out


REPOS = ["/work/acme/shop", "/work/acme/billing-api", "/work/acme/search", "/work/acme/docs"]


def settings():
    def repo(path, mine=None, level="pr", notes=None, protection=None, change=None):
        name = os.path.basename(path)
        eff = mine or None
        row = {"repo": path, "name": name, "key": name, "branch": "main", "level": level, "git_policy": "pr-only",
               "merge_policy": {"base": "main"}, "suggest": {"base": "main"}, "runner": "personal", "mine": mine,
               "effective": {"level": eff or "pr", "source": "repo" if mine else "default", "notes": notes or []}}
        if protection:
            row["protection"] = protection
        if change:
            row["change"] = change
        return row
    return {"ok": True, "config": "~/.ai-harness/config", "personal": {"HM_DELIVERY_LEVEL": "pr", "HM_HARVEST_AUTO": "1", "HM_SYNC_AUTO": "1",
            "HM_SYNC_AUTO_MERGE": "1", "HM_HARVEST_AUTO_DAILY_MAX": "5"},
            "repos": [repo(REPOS[0], mine="merge", protection={"approvals": 1, "checks": 2, "base": "main"}),
                      repo(REPOS[1], mine="deploy", notes=["저장소에 배포 확인·스모크 명령이 없어 병합까지만 함 — 아래에서 저장소 사실을 추가할 수 있음"],
                           protection={"approvals": 0, "checks": 1, "base": "main"}),
                      repo(REPOS[2]), repo(REPOS[3])]}


def impact():
    def series(vals):
        return [{"week": f"W{40 + i}", "value": v, "n": 0 if v is None else 4} for i, v in enumerate(vals)]
    good = {"name": "shop", "repo": REPOS[0], "project": "shop", "state": "done", "computed_at": ago(200), "cache_day": "2026-11-10",
            "installed": {"date": "2026-09-01"}, "window_days": 30, "matched_through": "2026-11-09",
            "assessment": {"status": {"key": "effective", "good": [{"by": "improvement", "n": 2}, {"by": "trend", "metric": "corrections_per_session"}], "bad": [], "gaps": []},
                           "trends": {"corrections_per_session": {"verdict": "down", "series": series([0.9, 0.8, None, 0.6, 0.5, 0.4]), "first": 0.85, "last": 0.45, "weeks": 5, "digested": 24},
                                      "missing_context_per_session": {"verdict": "flat", "series": series([0.3, 0.3, 0.2, 0.3, 0.3, 0.3]), "first": 0.3, "last": 0.3, "weeks": 6, "digested": 26}},
                           "metrics": {"corrections_per_session": {"comparable": False, "reason": "no_baseline_digests"},
                                       "missing_context_per_session": {"comparable": False, "reason": "no_baseline_digests"},
                                       "guard_blocks": {"after": 3}, "rework": {"comparable": False, "reason": "few_prs", "before_n": 4, "after_n": 6}}},
            "improvements": [
                {"date": "2026-10-02", "change": "add", "summary": "테스트를 고치기 전에 실패를 먼저 확인한다. 실패 확인 없이 고친 사례가 세 번 있었다.",
                 "expected": "고친 뒤에야 테스트가 틀렸다는 지적이 줄어든다", "artifact": "https://example.com/acme/shop/pull/101",
                 "result": {"verdict": "gone", "after_hits": 0, "observed": 14, "baseline": "batch", "before_hits": 3}, "before_observed": 9, "basis": "batch"},
                {"date": "2026-10-20", "change": "add", "summary": "마이그레이션 파일 이름은 날짜로 시작한다.",
                 "result": {"verdict": "reduced", "after_hits": 1, "observed": 11, "baseline": "window", "window_hits": 4}, "window_observed": 12},
                {"date": "2026-11-01", "change": "remove", "summary": "쓰이지 않던 배포 체크리스트 규칙을 지웠다.", "result": {"verdict": "hold"}, "observed_now": 3}]}
    bad = {"name": "billing-api", "repo": REPOS[1], "project": "billing-api", "state": "done", "computed_at": ago(300), "cache_day": "2026-11-10",
           "installed": {"date": "2026-09-15"}, "window_days": 30,
           "assessment": {"status": {"key": "attention", "good": [], "bad": [{"by": "improvement", "n": 1}], "gaps": []},
                          "trends": {"corrections_per_session": {"verdict": "insufficient", "series": [], "weeks": 2, "digested": 6}},
                          "metrics": {"corrections_per_session": {"comparable": False, "reason": "few_digests"},
                                      "guard_blocks": {"after": 0}, "rework": {"comparable": False, "reason": "no_rework"}}},
           "improvements": [{"date": "2026-10-11", "change": "add", "summary": "금액 계산은 정수(원)로만 한다.",
                             "result": {"verdict": "recurred", "after_hits": 3, "observed": 8, "baseline": "batch", "before_hits": 2}, "before_observed": 6, "basis": "batch"}]}
    poor = [{"name": n, "repo": r, "project": n, "state": "done", "computed_at": ago(400), "cache_day": "2026-11-10", "installed": {"date": "2026-10-20"},
             "window_days": 30, "assessment": {"status": {"key": k, "good": [], "bad": [], "gaps": [{"why": w}]}, "metrics": {}, "trends": {}}, "improvements": []}
            for n, r, k, w in [("search", REPOS[2], "insufficient", "few_recent_digests"), ("docs", REPOS[3], "no_sessions", "no_recent_sessions")]]
    return {"ok": True, "repos": [good, bad, *poor]}


def autofix():
    cands = {"at": ago(20), "error": None, "items": [
        {"signature": "datadog:9d8e7f6a5b4c3d2e", "provider": "datadog", "reason": "new", "count": 150, "culprit": "shop-api",
         "first_seen": ago(600), "last_seen": ago(3), "link": None, "meta": {"hash": "9d8e7f6a5b4c3d2e"},
         "title": "2026-11-10 10:59:41.802 ERROR trace_id:4af2c9e1b7d84a0f span_id:8142421225783121316 - OrderPreviewService:102: 주문 미리보기 첨부파일 복사에 실패했습니다. orderSn: 536"},
        {"signature": "datadog:1a2b3c4d5e6f7a8b", "provider": "datadog", "reason": "new", "count": 73, "culprit": "shop-api",
         "first_seen": ago(900), "last_seen": ago(40), "link": None, "meta": {"hash": "1a2b3c4d5e6f7a8b"},
         "title": "2026-11-10 08:42:50.538 ERROR trace_id:*** span_id:4895040075721877131 - RestControllerAdvice:203: \t오류 : StaleObjectStateException [Row was updated or deleted by another transaction]"},
        {"signature": "datadog:5b1c0d2e9f8a7b6c", "provider": "datadog", "reason": "new", "count": 41, "culprit": "shop-api",
         "first_seen": ago(2000), "last_seen": ago(50), "link": None, "meta": {"hash": "5b1c0d2e9f8a7b6c"},
         "title": "2026-11-10 09:14:15.264 ERROR trace_id:4af2c9e1b7d84a0f9c3e span_id:2694346509131183652 - CartController:88: 장바구니 합계 계산에 실패했습니다. cartSn: 1042"},
        {"signature": "datadog:0f0e0d0c0b0a0908", "provider": "datadog", "reason": "regressed", "count": 16, "culprit": "shop-worker",
         "first_seen": ago(5000), "last_seen": ago(70), "link": None, "meta": {"hash": "0f0e0d0c0b0a0908"},
         "title": "order_sync_failed"}]}
    detail = {"at": ago(5), "error": None, "detail": {"message": "주문 미리보기 첨부파일 복사에 실패했습니다. orderSn: <n>", "kind": "IllegalStateException",
              "service": "shop-api", "date": ago(3), "stack": "java.lang.IllegalStateException: copy failed\n  at acme.shop.order.OrderPreviewService.copy(OrderPreviewService.java)\n  at acme.shop.order.OrderPreviewController.preview(OrderPreviewController.java)"}}
    sig = lambda **k: {"project": "shop", "updated_at": ago(35), **k}
    repos = [
        {"repo": REPOS[0], "name": "shop", "project": "shop", "targeted": True, "check": {"at": ago(60), "code": 0, "label": "접근됨", "message": "ok datadog"},
         "ready": {"source": "local", "provider": "datadog", "summary": "service:shop-api env:prod", "credentials": "present", "code": 0},
         "signatures": [sig(signature="datadog:5b1c0d2e9f8a7b6c", status="skipped", stage="skipped", outcome="left_for_user"),
                        sig(signature="sentry:4410001", status="verifying", stage="observing", updated_at=ago(240))],
         "candidates": cands, "details": {"datadog:9d8e7f6a5b4c3d2e": detail}},
        {"repo": REPOS[1], "name": "billing-api", "project": "billing-api", "targeted": True, "check": None,
         "ready": {"source": "manifest", "provider": "sentry", "summary": "project billing-api", "credentials": "missing", "code": 4,
                   "problem": "Sentry 토큰이 없습니다. /ai-harness:setup에서 토큰을 저장하세요."},
         "signatures": [sig(project="billing-api", signature="sentry:4410293", status="pr_open", stage="pr", updated_at=ago(55))], "candidates": None, "details": {}},
        {"repo": REPOS[2], "name": "search", "project": "search", "targeted": False, "check": None,
         "ready": {"source": "local", "provider": "sentry", "summary": "project search", "credentials": "present", "code": 0}, "signatures": [], "candidates": None, "details": {}},
        {"repo": REPOS[3], "name": "docs", "project": "docs", "targeted": False, "check": None,
         "ready": {"source": "none", "provider": "", "summary": "", "credentials": "not_needed", "code": 5}, "signatures": [], "candidates": None, "details": {}},
    ]
    runs = [{"at": ago(35), "event": "finished", "project": "shop", "signature": "datadog:5b1c0d2e9f8a7b6c", "outcome": "left_for_user", "duration_s": 420, "cost_usd": 1.8},
            {"at": ago(80), "event": "skipped", "project": "shop", "reason": "daily_max"},
            {"at": ago(100), "event": "verify_error", "project": "search", "signature": "sentry:4409000"}]
    cfg = {"auto": True, "repos": ["shop", "billing-api"], "interval_minutes": 30, "daily_max": 3, "daily_unlimited": False,
           "max_attempts": 2, "budget_usd": 10}
    return {"ok": True, "config": cfg, "repos": repos, "runs": runs, "cost_usd": 12.4,
            "pr_hosts": [{"host": "bitbucket.org", "since": ago(95)}], "today": {"started": 1, "daily_max": 3}}


def transcript(item_id):
    msgs = [{"role": "user", "text": "배송비를 지역별 요금표에서 읽게 바꿔줘"},
            {"role": "assistant", "text": "## 확인한 것\n- 요금표는 `config/shipping.yml`에 있습니다.\n- 제주·도서 지역은 **추가 요금**이 붙습니다.\n\n```\nshipping:\n  jeju: 3000\n```\n스테이징에 올려 확인하겠습니다."},
            {"role": "tool", "text": "Bash: scripts/deploy.sh --env staging"}]
    return {"ok": True, "messages": msgs, "offset": 3, "start": 0, "reset": True,
            "question": [{"question": "반올림 방식을 고르세요", "options": [{"label": "은행가 방식", "description": "0.5는 짝수 쪽으로"}, {"label": "사사오입", "description": "0.5는 올림"}]}]
            if item_id == "w2" else None}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _json(self, code, body):
        raw = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        scenario = q.get("t", "demo")
        if u.path == "/":
            with open(TEMPLATE, encoding="utf-8") as f:
                html = f.read().replace("__DATA__", "null")
            raw = html.encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            return self.wfile.write(raw)
        if u.path == "/status.json":
            if scenario == "slow":
                time.sleep(3)
            if scenario == "error":
                return self._json(500, {"error": "status.sh failed"})
            return self._json(200, status(scenario))
        if u.path == "/settings":
            return self._json(200, settings())
        if u.path == "/impact":
            return self._json(200, impact() if scenario != "empty" else {"ok": True, "repos": []})
        if u.path == "/autofix":
            return self._json(200, autofix())
        if u.path == "/transcript":
            return self._json(200, transcript(q.get("id")))
        if u.path in ("/commands", "/repos"):
            return self._json(200, [] if u.path == "/commands" else REPOS)
        if u.path == "/hidden":
            return self._json(200, {"ok": True, "items": HIDDEN})
        if u.path == "/cleanup-preview":  # 실제 서버의 close_level과 같은 규칙으로 확인 수준을 싣는다(#306)
            it = next((i for i in status(scenario)["items"] if i.get("id") == q.get("id")), {})
            level = ("idle" if not it.get("live") else "busy" if it.get("status") == "busy" or it.get("state") == "running"
                     else "waiting" if it.get("status") != "idle" or it.get("permission") else "ask" if it.get("ask") else "idle")
            wt = ({"path": "/work/acme/shop", "removable": False, "reason": "작업 중인 세션은 파일이 바뀔 수 있어 지우지 않음"} if level == "busy"
                  else {"path": "/work/acme/shop", "branch": "fix/cart-total", "removable": True, "reason": WT_OK[1 if it.get("kind") == "bg" else 0]})
            return self._json(200, {"ok": True, "level": level, "worktree": wt})
        return self._json(404, {"error": "not found"})

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        try:
            req = json.loads(self.rfile.read(n) or b"{}")
        except ValueError:
            req = {}
        if self.path == "/cleanup-bulk":
            return self._json(200, bulk(req.get("t") or "demo", req))
        if self.path == "/autofix/detail":
            d = autofix()["repos"][0]["details"]["datadog:9d8e7f6a5b4c3d2e"]
            return self._json(200, {"ok": True, "message": "원문을 불러옴", "detail": d})
        if self.path == "/action" and req.get("action") == "cleanup" and req.get("id") == "w6" and req.get("confirm") != "busy":
            # 확인창을 연 사이 답 대기 세션이 일을 시작한 경우(#306): 서버가 더 무거운 수준을 돌려주고 화면은 다시 묻는다
            return self._json(200, {"ok": False, "confirm": "busy", "message": "세션 상태가 바뀌었음 — 다시 확인해 주세요"})
        return self._json(200, {"ok": True, "message": f"미리보기: '{req.get('action') or self.path}' 요청을 받았습니다(아무것도 바꾸지 않음)"})


if __name__ == "__main__":
    port = int(sys.argv[sys.argv.index("--port") + 1]) if "--port" in sys.argv else 8765
    srv = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"http://127.0.0.1:{port}/?t=demo", flush=True)
    srv.serve_forever()
