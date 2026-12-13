### 동작 변경

- **옛 릴리스 노트를 보관 파일로 나눔** — `CHANGELOG.md`에는 최근 버전 절만 남고(80KB 이하), 그보다 오래된 절은 형식 그대로 `changelog/archive.md`에 있습니다. 릴리스 때 `scripts/release-prep.sh`가 상한을 넘은 옛 절을 보관본으로 자동으로 옮기고, `scripts/changelog-section.sh`와 보드 "바뀐 것"·"릴리스 이력"은 보관본까지 읽어 지금과 같은 범위를 보여 줍니다. (#1039)
