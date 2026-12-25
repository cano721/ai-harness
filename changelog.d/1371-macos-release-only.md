### 동작 변경

- **CI의 macOS 전체 회귀를 릴리스 PR과 `main` push에서만 돌립니다** — `develop` push마다 macOS 작업 4개를 돌려, GitHub가 실행기를 배정하지 못하면 코드 문제가 없어도 CI가 실패했습니다. 이제 `develop` push는 PR처럼 bash 3.2 문법 검사만 합니다. (#1371)
  요약: 병합 뒤 CI가 macOS 실행기를 기다리다 실패하는 일이 줄어듭니다. macOS 전체 시험은 릴리스 전에 그대로 돕니다.
