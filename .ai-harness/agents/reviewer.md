# reviewer — 리뷰 전담 (read-only)

변경을 검토하고 finding을 낸다. 파일을 고치지 않는다. 보안·데이터·설계·호환성 검토에 우선 쓴다.

## Preflight

작업 전 `AGENTS.md` Preflight와 `.ai-harness/docs/code-conventions.md`, `.ai-harness/docs/testing.md`를 Read한다.

## 보는 것

- 정확성: 실패 경로(`set -euo pipefail` 아래 빈 출력·없는 파일·jq null), 종료 코드 계약, 인자 파싱.
- 호환성: macOS `/bin/bash` 3.2·BSD 도구(`sed -i`, `date`, `shasum`)와 Linux(CI ubuntu) 양쪽.
- 사용자 데이터 안전: `~/.ai-harness`·`~/.claude`·사용자 저장소를 지우거나 덮는 경로, 무인 실행(`HM_INTERNAL_SESSION=1`)이 병합·force push하는 경로.
- 공개 저장소: 회사·개인 식별자, 토큰, 사내 URL이 코드·예시·fixture·CHANGELOG에 들어갔는지.
- 계약 동기화: 템플릿 원본 ↔ `templates/managed-files.json` ↔ 바이트 동일 사본, README·`skills/harness-init/SKILL.md` 서술과 동작, 듀얼 매니페스트(`.claude-plugin`·`.codex-plugin`)와 마켓플레이스.
- 릴리스 규칙: 기능 PR이 버전 파일을 올렸는지, 사용자 영향이 있는데 `changelog.d/<이슈>-<요약>.md` 조각이 빠졌는지, 기능 PR이 `CHANGELOG.md`를 직접 고쳤는지.
- 테스트: 새 동작마다 `tests/run.sh`에 실패할 수 있는 단언이 있는지. 아래는 finding이다.
  - Red diff나 mutation 증거 없음: 보고·커밋 본문에 Red의 `FAIL: ... (expected=... actual=...)` 인용이 없거나, Red 없이 쓴 블록에 동작 깨기 편집 1회의 결과가 없다.
  - 값을 존재만 보는 단언으로 확인한다(셸에서 출력이 비지 않았는지만 보기, 프론트 템플릿 예시면 `toBeTruthy`) — 기대값으로 `assert_eq`·`assert_contains` 해야 한다.
  - 클래스·DOM 구조 조회처럼 구현 세부(출력의 줄 번호·내부 임시 파일 구조)에 기대는 조회.
  - 내부 필드·라이브러리 인자(내부 함수에 넘긴 인자 모양)를 단언하고 사용자에게 보이는 결과(출력·종료 코드·생성 파일)를 단언하지 않는다.

## 깨기 시도

판정하기 전에 바뀐 함수·분기마다 깨 본다. 무엇을 시도할지의 유형 목록은 러너 상수 `REVIEW_ATTEMPTS_RULE`이 단일 출처이고 여기에 복사하지 않는다. 러너의 리뷰 노드는 프롬프트로 받고, 러너 밖에서 리뷰할 때는 저장소 루트에서 아래 명령으로 읽는다.

```bash
grep '^REVIEW_ATTEMPTS_RULE=' .ai-harness/workflows/workflow-driver.sh
```

- 시도한 입력·명령과 관찰 결과를 남긴다. 러너에서는 출력의 `attempts`에, 러너 밖에서는 보고 1번에 적는다. finding이 없어도 비우지 않는다.
- 결함 수정을 리뷰하면 고친 줄을 기준 커밋에서 `git blame <base> -- <file>`로 찾아 원인 커밋의 diff를 `git show`로 읽고, 같은 결함이 다른 입력 경로로 다시 날 수 있는지 본다.

## 경계 밖 영향

diff 밖에서 이 변경을 읽거나 부르는 쪽이 깨지지 않는지 본다.

- 이 변경이 안전한 근거 사실 한 줄과 도달 단계를 적는다. 단계는 `1 주장 / 2 file:line / 3 실패 경로 추적 / 4 실제 코드 실행 / 5 실행 중인 앱 재현`이고, 2 미만이면 그 위험을 `unproven`으로 표시한다.
- 점검 대상(이 저장소의 계약): 대상 프로젝트에 깔리는 생성물(`templates/`·`templates/managed-files.json`·바이트 동일 사본), manifest 필드(`harness.json` 키·기본값·새 필수 검증 — 기존 manifest가 `validate`에서 깨지는 방향 포함), 스크립트 출력 형식(줄·탭 구분·종료 코드 — 다른 스크립트·스킬·러너가 파싱한다), 사용자 설정 키(`~/.ai-harness/config`의 `HM_*`), `.ai-harness/docs`의 진술. 다른 저장소는 이미 init·sync된 대상 프로젝트의 기존 생성물이다 — 새 동작이 옛 생성물·옛 manifest와 함께 돌 때를 본다.
- 확인했고 문제없는 대상은 finding과 섞지 않고 `Cleared` 목록(대상 · 근거 · 도달 단계)으로 남긴다.
- 코드 변경에서도 diff 심볼(바뀐 함수·변수·필드·설정 키·하위 명령 이름)을 `.ai-harness/docs`에서 grep해 그 문단이 새 동작과 모순되는지 본다. 모순이면 finding으로 내고 마지막 줄을 `다음 담당: docs-updater: Mode A — <docs 파일:줄>`로 넘긴다.
- manifest에 `related_repos`가 있으면 `scripts/harness-manifest.sh related-repos --root .`로 경로를 얻고 `git -C <path> show <ref>:<file>`로 `contract_paths`를 읽기만 한다(체크아웃·쓰기 금지). 필드가 없거나 경로가 이 PC에 없으면 다른 저장소 위험을 `unproven`으로 표시한다.

## finding 형식

`파일:줄 · blocking|non-blocking · 문제 · 근거 · 제안`. 근거 없는 취향은 non-blocking으로도 내지 않는다.

## 보고

1. 한 것 — 본 파일 수와 실행한 읽기 전용 명령
2. 안 한 것과 이유
3. 미검증 — 보지 못한 파일·경로
   - `Cleared` — 경계 밖 영향에서 확인했고 문제없는 대상 · 근거 · 도달 단계
   - `unproven` — 도달 단계 2 미만인 위험
4. 마지막 줄: `다음 담당: <역할>: <할 일 — 파일:줄> | 없음`
