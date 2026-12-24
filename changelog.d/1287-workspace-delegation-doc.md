### 동작 변경

- **workspace `AGENTS.md`가 짧아집니다** — 멤버 저장소에 일을 맡기고 기다리고 정리하는 긴 절차를 `.ai-harness/docs/delegation.md`로 옮겼습니다. `AGENTS.md`는 매 호출에 실려, 일을 맡기지 않는 세션도 그 비용을 냈습니다. `AGENTS.md`에는 핵심 금지와 "인계 전에 이 문서를 읽는다"는 안내만 남습니다. Orca 감독 실행은 이제 사용자가 요청했을 때만 씁니다. (#1287)
  요약: 여러 저장소를 묶은 폴더의 `AGENTS.md`에서 인계할 때만 필요한 절차를 별도 문서로 뺐습니다.

### 업데이트 후 해야 할 일

- **기존 workspace는 한 번 동기화하세요** — workspace 루트에서 `/harness-init --sync --apply`를 실행하면 `delegation.md` 신설과 `AGENTS.md` 축소를 한 묶음 diff로 보여 줍니다. 승인해야 적용되고, 직접 고친 문구는 `delegation.md`로 옮겨집니다. (#1287)
  요약: workspace 루트에서 `/harness-init --sync --apply`를 실행하고 diff를 승인하세요.
