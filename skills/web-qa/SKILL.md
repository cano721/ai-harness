---
name: web-qa
description: Old name of the qa skill, kept as an alias until v0.115.0. Use /qa with the web target instead for hands-on QA of web features (QA 해줘, 검증해줘, 재검증해줘, 지라 올려).
---

# /web-qa → /qa (별칭)

이 스킬은 `/qa`로 이름이 바뀌었다. `/qa`를 대상 `web`으로 불러라.

- 같은 요청을 `/qa`(Codex는 `$qa`)에 넘기고 대상은 `web`으로 둔다. 절차·증거 계층·보드·Jira 규칙은 `/qa` 본문을 따른다.
- 스크립트도 옮겨졌다: `scripts/qa.py`, web 대상 CDP 어댑터 `scripts/qa-web-cdp.js`. 환경 변수 `WEB_QA_CDP_URL`은 그대로 쓴다.
- 이 별칭은 v0.115.0에서 제거된다.
