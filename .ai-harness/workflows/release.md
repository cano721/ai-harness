# Release — ai-harness

노드·전이의 계약은 `.ai-harness/workflows/release-graph.json`이 단일 출처다. 이 문서는 그 그래프를 이 저장소에서 실행할 때 쓰는 **프로젝트 사실**만 적는다. 저장소 사실(브랜치·접두어·확장점 명령)은 `.ai-harness/harness.json`의 `release_policy`에 있고, 러너(`.ai-harness/workflows/workflow-driver.sh start --workflow release --version <x.y.z>`)가 읽는다. 실행 중인 런을 멈추거나 기다리거나 이을 때는 `.ai-harness/workflows/runner-control.md`를 따르고, stop·wait 전에 그 파일을 Read한다. 사람 절차의 원본은 `CONTRIBUTING.md` "릴리스"다.

## 1. 버전

- SemVer. `changelog.d/` 조각과 `CHANGELOG.md`의 `## Unreleased`의 소제목에 `### 새 기능`이나 `### 동작 변경`이 있으면 MINOR, 버그 수정·문서만이면 PATCH. MAJOR는 사람이 정한다(`--version`).
- plan은 러너가 모델 없이 한다. `--version`이 없으면 `release_policy.bump_cmd`가 위 규칙으로 `minor`·`patch`를 내고 러너가 최신 태그와 버전 파일 현재 값(`release_policy.version_cmd` = `jq -r .version release.json`) 중 큰 값에 적용한다. 같은 태그·최신 태그 이하·현재 값 이하면 근거와 함께 사람에게 넘긴다. 러너는 `origin/develop`의 임시 snapshot에서 `prepare_cmd`를 미리 실행해 조각 형식·빈 릴리스를 승인 전에 잡는다.
- 버전 파일 네 곳(`.claude-plugin/plugin.json`·`.codex-plugin/plugin.json`·`release.json`의 `version`, `CHANGELOG.md` 버전 절)은 릴리스 커밋의 `scripts/release-prep.sh <version>`(= `prepare_cmd`)만 바꾼다. `release-prep.sh`가 조각과 Unreleased 본문을 합쳐 버전 절을 만들고 조각을 지운다. 조각도 Unreleased 본문도 없거나 조각 형식이 틀리면 실패하고 러너는 사람에게 넘긴다.

## 2. 검증 명령

러너 plan이 `release_policy.checks`에서 읽는 `checks`(릴리스 커밋 뒤 한 번. 릴리스는 prepare가 자른 develop 시점이라 그 뒤 develop이 움직여도 따라잡지 않고 다시 돌리지 않는다):

```bash
scripts/release-prep.sh --check
bash tests/run.sh --lint
```

`release_policy.final_checks`에서 읽는 `final_checks`(이 저장소의 PR 직전 검사와 같다). 이 저장소에는 원격 CI(`test` 워크플로 — 전체 회귀·shellcheck, macOS bash 3.2 포함)가 있으므로 러너는 로컬에서 돌리지 않고 릴리스 PR의 원격 CI를 최종 관문으로 쓴다. 맡긴 명령은 progress·PR 본문·`status`·완료 보고에 남고, 그 CI가 실패하면 병합·태그 없이 사람에게 넘긴다. 릴리스 브랜치에 CI 설정이 없을 때만 prepare가 로컬에서 돌린다. 바꿀 때는 이 절과 manifest를 같이 고친다:

```bash
bash tests/run.sh
bash -n scripts/*.sh scripts/board/*.sh tests/*.sh
npx --yes shellcheck -S style -x scripts/*.sh scripts/board/*.sh tests/*.sh
```

## 3. publish 노드(러너)가 하는 일

- 릴리스 브랜치: 러너가 `origin/develop`에서 딴 `release/v<x.y.z>`. 커밋은 러너가 만든 `chore: release v<x.y.z>` 그대로 두고 일반 push한다.
- PR: 러너가 `gh pr create --base main --title "chore: release v<x.y.z>" --milestone "v<x.y.z>"`(마일스톤이 열려 있을 때, 없으면 마일스톤 없이)로 연다. 본문은 plan(`brief.md`)·snapshot·검사다. 열린 PR이 있으면 그것을 쓰고, 그 PR이 `main`이 아닌 곳을 향하면 사람에게 넘긴다.
- 원격 CI: GitHub Actions `test` 워크플로 — `gh pr checks <PR> --watch`. 2절의 `final_checks`를 대신하는 최종 관문이다.

## 4. 병합은 merge commit만

릴리스 PR만 merge commit으로 병합한다(`gh pr merge --merge`). squash로 넣으면 `develop`의 커밋이 `main`의 조상이 되지 않아 두 브랜치가 영구히 갈라지고, 릴리스 뒤 `develop`의 fast-forward 동기화가 실패하며 다음 릴리스 PR마다 이미 나간 변경이 다시 올라온다. 러너는 병합 방식을 `merge`로 고정하고, 저장소가 merge commit을 허용하지 않으면 병합하지 않는다.

병합 뒤 `main` CI: 병합 커밋의 부모가 릴리스 PR CI가 본 `main` 끝과 PR head이고 트리가 그 CI의 `refs/pull/<N>/merge`와 같으면, 러너는 같은 트리를 다시 검사하는 `main` CI를 기다리지 않고 비교한 SHA를 progress와 `post_merge.target_ci`(`reported: same_tree`)에 남긴다. 그 사이 `main`이 움직였거나 확인할 수 없으면 이유를 남기고 `main` CI를 기다린다.

## 5. 태그·확인·기록

- 노트: `scripts/changelog-section.sh <version>`(= `notes_cmd`) + `--generate-notes`(PR 목록). 노트가 비면 태그를 만들지 않는다 — 노트 없이 태그만 오르면 `release` 워크플로가 실패한다.
- 확인(단계 `deploy`): `scripts/release-verify.sh <version>`(= `verify_cmd`) — 태그 `v<x.y.z>`의 `release` 워크플로가 성공했고 `origin/main`의 `release.json`이 그 버전인지. 진행 중이면 실패하고 러너가 60분까지 resume으로 다시 본다.
- 기록: `scripts/release-milestone.sh <version>`(= `record_cmds`) — 마일스톤 `v<x.y.z>`를 닫고 다음 MINOR(`v<x>.<y+1>.0`)가 없으면 연다.
- 동기화: 러너는 `develop`·`main`에 push하지 않고 PR도 열지 않는다. ff가 되면 보고에 남긴 `git switch develop && git merge --ff-only origin/main && git push origin develop`을 사람이 실행한다. 릴리스 snapshot 뒤 `develop`이 움직여 ff가 안 되면 보고에 남긴 main → develop 병합 PR(`gh pr create --base develop --head main --title "chore: sync main into develop after v<x.y.z>" …` 뒤 `gh pr merge <PR> --merge`)을 merge commit으로 넣는다 — squash하면 `main`이 `develop`의 조상이 되지 않아 다음 동기화도 갈라진다. PR 없이 하려면 `git switch develop && git merge --no-ff origin/main && git push origin develop`. 이 병합이 릴리스 커밋이 지운 `changelog.d/` 조각을 `develop`에서도 지워 다음 릴리스에 다시 실리지 않는다. 보고와 PR 본문의 "빠진 커밋 N개"는 다음 릴리스에 실린다.
