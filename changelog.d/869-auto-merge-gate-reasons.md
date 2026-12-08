### 버그 수정

- **이슈 감시 큐 자동 병합 관문이 테스트·changelog 조각을 보호 경로로 막지 않고, 독립 리뷰가 사람에게 넘긴 이유를 남긴다** — `guard`·`secret`·`credential`·`identifier-scan` 이름 패턴은 이제 루트 `tests/**`·`changelog.d/**`·`docs/**` 파일에 걸지 않습니다(`scripts/db-scan-guard.sh` 같은 실제 가드와 어디서나 막는 `.env`·`*.pem`·`*.key`·`CODEOWNERS`는 그대로 보호). 독립 리뷰의 판정 본문(결론·지적)은 PR마다 `~/.ai-harness/auto-merge/reviews/`에 남고 탈락 기록의 `review_file`이 그 경로를 가리키며, needs-review 코멘트에 지적 요약이 붙습니다(로컬 절대경로는 가림). 리뷰가 시간 초과·예산 초과·실행 오류·판정 줄 없음으로 판정을 못 내면 `independent_review_failed` 대신 `independent_review_error:timeout`·`budget`·`error`·`no_verdict` 등으로 기록합니다. (#869)
