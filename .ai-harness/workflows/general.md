# General — ai-harness

노드·전이·수리 한도의 계약은 `.ai-harness/workflows/general-graph.json`이 단일 출처다. 이 문서는 이 저장소의 프로젝트 사실만 적는다. 러너(`.ai-harness/workflows/workflow-driver.sh --workflow general`)가 있으면 러너로 실행한다. 실행 중인 런을 멈추거나 기다리거나 이을 때는 `.ai-harness/workflows/runner-control.md`를 따르고, stop·wait 전에 그 파일을 Read한다.

## 1. 다루는 일

폴더·파일 이동, 이름 바꾸기, 규칙 문서 정리, 설정 제거처럼 새 동작도 결함 수정도 아닌 저장소 변경이다.

- 이 저장소는 플러그인 원본이라 `scripts/`·`skills/`·`templates/`의 문구도 제품 동작이다. 스크립트 출력·종료 코드, 스킬 절차, 템플릿 내용이 달라지면 이 워크플로가 아니라 `/implement-feature`(결함이면 `/fix-bug`)다.
- 바꾸는 파일이 1~2개이고 이동·삭제·이름 바꾸기가 없고 규칙 문서가 아니면 워크플로 없이 직접 고쳐도 된다.

## 2. Change Brief (승인 게이트)

범위 / 비범위, 옮기거나 지울 이름과 참조 전수표, 남길 참조와 이유, 경로별 담당, 검증 명령, 사용자 영향이 있으면 CHANGELOG 조각 `changelog.d/<이슈>-<요약>.md` 초안(형식은 `CONTRIBUTING.md`). 승인은 사용자 설정 `~/.ai-harness/config`의 `HM_APPROVAL_REPOS`(저장소별 매칭) > `HM_APPROVAL` > 기본 `human` 순으로 정한다.

옛 참조를 남겨도 되는 곳은 지난 기록뿐이다: `CHANGELOG.md`(릴리스된 버전 절)와 이미 병합된 이슈의 `changelog.d/` 조각. 그 밖의 파일을 남기려면 Brief에 이유를 적는다.

## 3. 담당

| 경로 | 담당 |
|---|---|
| `AGENTS.md`·`CLAUDE.md`·`.ai-harness/workflows/*.md`·`.ai-harness/agents/`·`.claude/agents/`·`.codex/agents/`·`.claude/settings.json`·`feature-runner-model` 스킬 | maintainer |
| `scripts/`·`skills/`·`templates/`·`agents/`·`hooks/`·`catalog/`·`evals/`·`docs/`·`README.md`·`CONTRIBUTING.md`·`.github/workflows/`·`changelog.d/` | developer |
| `tests/` | test-engineer |
| `.ai-harness/docs/` | docs-updater |

- 관리 생성물(`.ai-harness/harness.json`의 `managed_files`)은 손으로 고치지 않는다. `templates/` 원본을 developer가 바꾸고 `scripts/place-managed-file.sh --root . --path <경로>`로 다시 만든다.
- `templates/`의 파일을 옮기면 `templates/managed-files.json`의 `source`, `skills/`의 폴더를 옮기면 `scripts/board/guide.json`의 `id`도 참조다.
- 관리자 검토가 필요한 경로: 없음(CODEOWNERS를 두지 않는다).

## 4. 검증 명령

라운드마다(Brief의 `checks`): `bash tests/run.sh --changed`, `bash tests/run.sh --lint`. 러너가 대상마다 잔존 참조 검사를 여기에 더한다. 전체 회귀(`final_checks`)와 버전 파일 검사는 `implement-feature.md` 4절과 같다. `-j`는 적지 않는다.

테스트 fixture와 단언도 옛 이름을 부른다. `tests/`의 참조는 test-engineer가 고친다.

## 5. publish 노드가 쓸 사실

`implement-feature.md` 5절과 같다: 기준 `develop`, 브랜치 `chore/<요약>`(문서만이면 `docs/<요약>`, 이슈가 있으면 `chore/<이슈번호>-<요약>`), 커밋 `chore: ... (#<이슈>)`, `gh pr create --base develop`(일반 PR, 본문 `Closes #<이슈>`), 원격 CI `gh pr checks <PR> --watch`. 버전 파일은 올리지 않는다.

## 6. 이슈 트래커

GitHub Issues(`gh issue view <n>`). 러너의 `general`은 `--issue`를 받지 않으므로 이슈 본문을 요청문에 넣는다. 상태 전환은 하지 않는다.
