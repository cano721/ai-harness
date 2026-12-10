### 동작 변경

- **release 런의 plan·publish를 모델 없이 러너가 한다** — 버전 확인과 PR 열기는 판단이 필요 없는데 모델 세션을 띄워 느리고 결과가 흔들렸다. (#1027)
  요약: plan은 origin 태그와 `origin/<source>` 임시 snapshot에서 `version_cmd`·`bump_cmd`·`prepare_cmd`(미리 실행)를 돌려 버전을 정하고, 이미 있는 태그·최신 태그나 버전 파일 현재 값 이하·조각 오류면 근거와 함께 사람에게 넘깁니다. publish는 릴리스 브랜치를 일반 push하고 `release_policy.base`로 PR을 열며, 열린 PR이 있으면 그것을 씁니다. 진행 로그의 전이 줄 끝에 노드 소요 `(<N>s)`가 붙고 state `history[]`에 `seconds`가 남습니다(모든 워크플로).

### 업데이트 후 해야 할 일

- `.ai-harness/harness.json`의 `release_policy`에 `--version` 없이 릴리스하려면 `bump_cmd`(`major`·`minor`·`patch`를 출력), 버전 파일 비교에는 `version_cmd`(현재 `x.y.z`를 출력), 릴리스 브랜치 검증 명령에는 `checks`·`final_checks`(명령 배열)를 넣습니다. 넣지 않으면 `--version`이 필요하고 검증 명령은 `--check`만 돕니다. (#1027)
