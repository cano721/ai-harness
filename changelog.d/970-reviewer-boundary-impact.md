### 새 기능

- `/harness-init`이 만드는 reviewer 페르소나에 "경계 밖 영향" 절이 기본으로 들어갑니다. 리뷰어는 변경이 diff 밖에서도 안전한 근거와 그 도달 단계(1 주장 ~ 5 실행 중인 앱 재현)를 적고, 2 미만이면 `unproven`으로 표시합니다. 요청·응답 계약(JSON 키·원시 타입 기본값·새 필수 검증)·DB 컬럼·메시지 큐 페이로드·다른 저장소·feature flag·`.ai-harness/docs` 진술을 보고, 문제없는 대상은 `Cleared` 목록으로 따로 남깁니다. diff 심볼이 나오는 `.ai-harness/docs` 문단이 새 동작과 어긋나면 docs-updater Mode A로 넘깁니다 (#970)
- manifest에 선택 필드 `related_repos: [{name, path, contract_paths}]`를 둘 수 있습니다(코드·기획 저장소 공통). `harness-manifest.sh validate`가 형식을 검사하고, 새 하위 명령 `harness-manifest.sh related-repos --root .`가 저장소 경로(`product-repo`와 같은 해석, 링크된 worktree 포함)와 계약 경로를 냅니다. 리뷰어는 그 저장소의 계약 파일을 `git -C <path> show <ref>:<file>`로 읽기만 합니다. 경로가 이 PC에 없으면 경고 한 줄만 내고 진행합니다 (#970)

### 업데이트 후 해야 할 일

- `/ai-harness:harness-sync`를 돌려 "보호 파일 후속 조치" 표의 reviewer "경계 밖 영향" 제안 행을 확인하고, 승인하면 반영합니다. 같은 계약을 쓰는 다른 저장소가 있으면 `.ai-harness/harness.json`에 `related_repos`를 추가합니다 (#970)
