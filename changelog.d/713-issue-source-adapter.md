### 새 기능

- **이슈 소스 어댑터** — `scripts/issue-source.sh`가 GitHub·Jira·사용자 명령(command) 이슈를 같은 형식으로 조회(`fetch`·`candidates`)하고 상태 표시(`harness:` 라벨, Jira는 statusCategory 전환 + `harness-` 라벨)·코멘트·PR 연결을 한다. 설정은 개인 로컬 `~/.ai-harness/issues/<project_id>.json`, 없으면 origin의 GitHub를 쓴다. (#713)
  요약: 이슈 기반 실행(#712)의 바탕으로, 트래커마다 다른 조회·상태 전환을 한 계약으로 감춥니다. Jira는 설정한 저장소에서만 쓰고, 완료된 이슈는 바꾸지 않습니다.
