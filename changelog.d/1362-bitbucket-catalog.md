### 새 기능

- **기본 스킬 카탈로그에 `bitbucket` 추가** — Bitbucket Cloud를 쓰는 팀은 개인 스킬을 각자 만들어야 했고, `/setup team`도 팀의 `skills/bitbucket.md`를 받지 않았습니다. 이제 `/ai-harness:setup`에서 고르면 설치·토큰 발급 안내·연결 확인까지 하고, 팀 규칙도 받습니다. PR 조회·생성·승인과 브랜치·커밋·파이프라인 조회를 하며 병합은 하지 않습니다. PR 댓글은 목록과 줄바꿈이 한 문단으로 붙지 않게 형식을 맞춰 올립니다. (#1362)
  요약: `/ai-harness:setup`에서 Bitbucket을 고르면 PR을 보고 만들고, 읽기 좋은 댓글을 남길 수 있습니다. 팀마다 다른 댓글 규칙은 `skills/bitbucket.md`에 적습니다.
