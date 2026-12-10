### 새 기능

- manifest `design_system.surfaces`로 한 저장소의 여러 제품 표면에 규칙·토큰 모드·메뉴·화면 폭을 따로 둡니다. `harness-manifest.sh design-system --surface <id>`·`design-surfaces`로 읽고, `/design-screen`은 요청에서 표면을 골라 그 기준만 쓰며, `/prototype-kit`은 표면과 메뉴를 manifest에서 먼저 읽습니다. `surfaces`가 없으면 지금과 같습니다. (#1033)
