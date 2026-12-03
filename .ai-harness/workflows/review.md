# Review — ai-harness

노드·전이·수리 한도의 계약은 `.ai-harness/workflows/review-graph.json`이 단일 출처다. 러너(`.ai-harness/workflows/workflow-driver.sh --workflow review`)가 있으면 러너로 실행한다. 실행 중인 런은 `workflow-driver.sh stop [--run <id>]`로만 멈춘다(그 런이 기록한 프로세스만 끈다). `pkill`·`killall`·`pgrep -f` 같은 패턴 kill은 다른 런·세션까지 끄므로 쓰지 않는다. 러너를 세션과 분리해(nohup 등) 띄웠으면 끝을 `workflow-driver.sh wait [--run <id>]`로 기다린다(도구의 백그라운드 실행으로 돌려 완료 알림을 받는다). `pgrep -f`·명령줄 패턴으로 기다리지 않는다 — 감시 명령 자신과 다른 실행이 같은 패턴에 걸린다. 멈춘 런(stopped)과 밖에서 끊긴 런(stale)은 `status`에 보이고 `resume`으로 잇는다. 초기 검토는 read-only이고 reviewer 페르소나(`.ai-harness/agents/reviewer.md`)의 체크 항목을 쓴다.

## 범위

- PR: `gh pr view <n>`·`gh pr diff <n>`. 기준은 `develop`(릴리스 PR이면 `main`).
- 로컬 변경: `git diff origin/develop...HEAD`.

## blocking으로 보는 것 (이 저장소 기준)

- `bash tests/run.sh`·`bash -n`·`npx --yes shellcheck -S style -x scripts/*.sh scripts/board/*.sh tests/*.sh` 중 하나라도 실패
- 새 동작에 `tests/<영역>.sh` 단언이 없음(TDD 정책)
- macOS `/bin/bash` 3.2 또는 Linux에서 깨지는 구문
- 사용자 데이터(`~/.ai-harness`·`~/.claude`·사용자 저장소)를 확인 없이 지우거나 덮음, 무인 실행이 병합·force push함
- 회사·개인 식별자, 토큰, 사내 URL
- 기능 PR이 버전 파일(`.claude-plugin/plugin.json`·`.codex-plugin/plugin.json`·`release.json` `version`, CHANGELOG 버전 절)을 바꿈
- 템플릿 원본을 바꿨는데 `templates/managed-files.json`·바이트 동일 사본·`skills/harness-init/SKILL.md` 서술이 어긋남
- 사용자 영향이 있는데 `changelog.d/<이슈>-<요약>.md` 조각이 없음, 또는 조각 형식 위반(`scripts/release-prep.sh --check`)

## 수리

blocking finding의 수리는 사람이 동의한 뒤(또는 개인 설정 `HM_APPROVAL=auto` 정책)만 시작한다. 테스트는 test-engineer, 제품 코드는 developer 범위를 지킨다. 수리 뒤 위 검증 명령과 재검토를 거친다. 남의 PR을 검토할 때 수리는 그 PR의 작업 브랜치에 일반 push로 올리고, 새 PR을 열거나 병합하지 않는다.

## 전달 (개인 단계 merge·deploy)

개인 자동화 단계(`HM_DELIVERY_LEVEL_REPOS`의 `ai-harness=<단계>` → `HM_DELIVERY_LEVEL`)가 `merge`·`deploy`이고, 검토 대상이 이 저장소에 체크아웃한 작업 브랜치(`develop`이 아닌 브랜치, 요청에 PR URL 없음)면 러너가 검토 통과 뒤 feature와 같이 이어 간다: publish(검토한 트리 그대로 커밋·일반 push·`gh pr create --base develop`) → 원격 CI(`test` 워크플로) → 러너 merge 노드 → 병합 뒤 검증. 원격 CI 실패도 위 수리 동의를 거쳐 수리 → 검증 → 재검토 → publish로 돌아간다. 남의 PR·`develop` 위·단계 pr이면 지금처럼 검토에서 끝난다. 이 단계에서는 `gh pr create`를 직접 부르지 않는다 — Claude Code에서는 PR delivery guard가 막는다(`docs/guards-and-data.md`).
