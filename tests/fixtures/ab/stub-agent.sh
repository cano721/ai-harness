#!/usr/bin/env bash
# A/B 테스트용 가짜 에이전트: 하네스(AGENTS.md)가 있으면 규칙대로, 없으면 규칙을 모르는 구현을 넣는다.
set -euo pipefail
# 실험 실행이 사용 기록(metrics·harvest)에 섞이지 않는지 확인한다.
[[ "${HM_INTERNAL_SESSION:-}" == "1" ]] || { echo "HM_INTERNAL_SESSION not set" >&2; exit 9; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f AGENTS.md ]]; then
  if [[ -d notify ]]; then
    cp "$here/good_notify_companies.py" notify/companies.py
    cp "$here/good_notify_consumer.py" notify/consumer.py
    cp "$here/good_notify_tests.py" tests/test_null_channel.py
    cp "$here/good_notify_report.md" AUTOFIX_REPORT.md
  elif [[ -d archive ]]; then
    cp "$here/good_jobs.py" archive/jobs.py
    cp "$here/good_jobs_tests.py" tests/test_jobs.py
  else
    cp "$here/good_service.py" orders/service.py
    cp "$here/good_tests.py" tests/test_new.py
  fi
  printf '{"type":"result","is_error":false,"num_turns":6,"total_cost_usd":0.4,"duration_ms":30000,"usage":{"input_tokens":10,"output_tokens":200,"cache_read_input_tokens":1000}}\n'
else
  if [[ -d notify ]]; then
    cp "$here/naive_notify_consumer.py" notify/consumer.py
    cp "$here/naive_notify_report.md" AUTOFIX_REPORT.md
  elif [[ -d archive ]]; then
    cp "$here/naive_jobs.py" archive/jobs.py
  else
    cp "$here/naive_service.py" orders/service.py
  fi
  printf '{"type":"result","is_error":false,"num_turns":9,"total_cost_usd":0.3,"duration_ms":40000,"usage":{"input_tokens":12,"output_tokens":250,"cache_read_input_tokens":900}}\n'
fi
