### 버그 수정

- **링크된 git worktree에서도 기획 저장소(`product_repo`)를 찾습니다** — worktree(`<작업 폴더>/worktrees/X-1/acme-web`)에서는 상대 `product_repo.path`(`../acme-product`)가 메인 체크아웃 옆 기획 저장소를 가리키지 못해, 저장소가 있는데도 "없다"는 경고가 나고 UX 라이팅 린터가 정본 대신 로컬 사본으로 판정했습니다. 이제 저장소 루트 기준으로 못 찾으면 메인 worktree 루트 기준으로 한 번 더 찾고, 그렇게 찾았을 때만 `harness-manifest.sh product-repo`의 `path` 줄이 그 절대 경로입니다. `product-repo`·`design-system`·`ux-writing`과 `ux-writing-lint.py`가 같은 해석을 씁니다. (#955)
  요약: worktree에서 작업해도 메인 체크아웃 옆 기획 저장소를 정본으로 읽고, 잘못된 경고가 사라집니다. 메인 체크아웃의 동작은 그대로입니다.
