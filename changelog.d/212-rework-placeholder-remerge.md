### 동작 변경

- **재작업 비율이 자리표시 키·같은 브랜치 재머지를 뺀다** — 번호가 0으로만 된 이슈 키(예: `ABC-0000`)의 PR과, 같은 소스 브랜치를 다른 base(hotfix·release)에 다시 머지한 PR을 `rework.sh`가 기본으로 집계에서 뺍니다. 뺀 건수는 결과 JSON의 `excluded.placeholder_key`·`excluded.same_branch_remerge`에 나오고, harness-impact 리포트의 재작업 비율에도 반영됩니다. (#212)
