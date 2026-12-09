### 동작 변경

- release 런은 prepare 때 자른 develop 시점을 릴리스하고, 그 뒤 develop이 움직여도 따라잡기·검사 재실행 없이 끝까지 간다. 보고와 PR 본문에 릴리스 시점 커밋과 빠진 커밋 수가 남는다. 릴리스 뒤 develop이 main으로 ff되지 않으면 main→develop merge commit PR 명령을 안내한다 (#925)
