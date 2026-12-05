### 새 기능

- 코드 저장소 manifest에 `product_repo`가 있으면 하네스 생성물이 기획 저장소 정책을 따릅니다: AGENTS.md Preflight가 같은 이름 브랜치의 정책 문서를 먼저 읽게 하고(`git -C <product> show <branch>:<path>`), `domain.md`는 사용자에게 보이는 규칙을 정책 절 포인터로만 적으며, docs-updater는 규칙이 바뀌면 정책 쪽 변경을 제안합니다. `scripts/harness-manifest.sh product-repo`는 `product_repo.path`가 이 PC에 없으면 경고만 하고 진행합니다. `product_repo`가 없으면 생성물은 그대로입니다 (#764)
