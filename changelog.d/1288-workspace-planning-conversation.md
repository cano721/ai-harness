### 새 기능

- `scripts/harness-manifest.sh product-root --root <폴더>`가 기획 저장소 루트를 절대 경로로 냅니다. 기획 저장소면 그 폴더, manifest 없이 규칙 문서(`.ai-harness/docs/skill-rules/*.md`)만 둔 저장소도 그 폴더를 냅니다. workspace 루트면 `kind: product` 멤버를 모두 냅니다(`kind`가 없는 옛 멤버는 멤버 자신을 보고 판정). 코드 저장소에서는 아무것도 내지 않고, 연결된 기획 저장소는 기존처럼 `product-repo`로 찾습니다.

### 동작 변경

- 기획 스킬(`/plan-start`·`/policy-sync`·`/testcase-write`·`/decision-needed`·`/meeting-notes`·`/catalog`·`/persona-ux-check`·`/policy-lookup`·`/policy-code-check`·`/dev-request`·`/prototype-kit`·`/qa-board`·`/issue` story-sync)이 기획 저장소를 `product-root`로 찾습니다. 그래서 workspace 루트에서도 멈추지 않고 기획을 대화로 이어 갑니다. 이때 그 멤버의 `AGENTS.md`(있으면 `CLAUDE.md`)와 저장소 규칙 문서를 그 저장소에서 연 세션과 똑같이 따릅니다. 쓰기는 멤버 Git 규칙대로 멤버 worktree의 작업 브랜치에서만 하고, 멤버 본 체크아웃은 건드리지 않습니다. 기획 멤버가 여럿이면 어느 멤버로 할지 묻습니다.
- `/plan-start` 러너 모드를 workspace 루트에서 시작하면 멤버 worktree를 작업 폴더로 두고 그 멤버의 러너를 띄웁니다. 그래프 생성물이 없거나 worktree를 만들 수 없으면 대화 모드를 제안합니다. 규칙 문서가 있는 멤버에서 "멤버 세션을 열거나 `/cd` 하라"고 안내하고 멈추던 동작은 없어졌습니다.
- workspace AGENTS.md의 기획·디자인 라우팅 규칙이 바뀝니다. 기획은 workspace 세션에서 대화로 진행하고(기획 멤버 규칙 적용), 끝나면 `dev-request`로 코드 멤버에 인계합니다. 멤버 worktree 백그라운드 세션 인계는 범위가 정해진 비대화 작업에만 씁니다.

### 업데이트 후 해야 할 일

- 기획 저장소 멤버가 있는 기존 workspace는 `/harness-init --sync`를 실행하세요. 제안되는 AGENTS.md 라우팅 문구·멤버 표 비고 diff를 확인하고 수락하면 됩니다. 직접 고친 문구는 덮어쓰지 않습니다. (#1288)
