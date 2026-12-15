### 버그 수정
- 자동 harvest가 ssh 설정 별칭(`github-work:org/repo`)·`git@` 이외 사용자(`user@host:path`)·`git://`·`git+ssh://` origin을 가진 저장소를 임시 clone으로 오판해 건너뛰던 문제를 고쳤습니다. 이제 origin이 로컬 경로·`file://`일 때만 건너뜁니다. (#1205)
