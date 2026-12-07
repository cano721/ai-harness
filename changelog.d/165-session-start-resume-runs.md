### 새 기능

- **새 세션이 미완료 러너 실행을 찾아 이어가게 안내한다** — 러너 `start`가 `state.json`에 `origin` URL과 `git_common_dir`(git common-dir 절대경로)을 함께 남기고, Claude Code 세션 시작 hook이 같은 저장소의 끝나지 않은 실행(`done`·`abandoned`·`fix_list`와 issue-auto 무인 실행 제외, 7일 안에 활동, 현재 브랜치 우선) 하나를 run·node·status·남은 finding 수·`resume` 명령(러너가 아직 도는 실행은 `wait` 명령)을 담은 한 줄로 모델 컨텍스트에 알립니다. 다른 worktree에서 시작한 실행도 원본 체크아웃의 새 세션에서 찾을 수 있습니다. (#165)
