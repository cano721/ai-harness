### 새 기능

- **배포 뒤 `/qa` 검증을 그래프 러너가 확인합니다** — 개인 단계가 `deploy`이면 병합 뒤 검증에 `qa` 단계가 스모크 다음, 재발 추적 앞에 들어갑니다. 화면·동작 검증(`ui_review`·`behavior_review`)이 돈 런은 `qa.py board --run <런 ID>`로 이은 `/qa` 보드에 열린 P1 이슈가 없어야 끝나고, 증거가 없으면 실행 폴더에 `qa-request.md`를 남기고 사람 판단으로 멈춥니다. `skip-qa --run <id> --reason "<사유>"`로 건너뛸 수 있고, 사유는 완료 보고에 `qa 미실행: <사유>`로 남습니다. (#1317)
  요약: 화면·동작이 바뀐 배포는 /qa 증거나 건너뛴 사유가 있어야 완료됩니다.
- **러너 밖에서 이슈를 완료로 바꿀 때 `/qa` 증거를 확인하는 QA close guard를 더했습니다** — Claude Code에서 `gh issue close`, `issue-source.sh close`, Jira 완료 전환(목표 상태 범주 done)을 하기 전에, 그 이슈 키로 만든 `/qa` 보드(`qa.py board --issue-key <키>`가 남기는 `~/.ai-harness/qa/index.json`)가 없으면 막고 안내합니다. 화면·동작 변경이 없는 이슈는 명령 앞에 `HM_QA_SKIP_REASON="<사유>"`를 붙이면 통과하고 `qa/skips.jsonl`에 기록됩니다. 끄려면 `HM_QA_CLOSE_GUARD=0`. (#1317)
  요약: 이슈를 닫기 전에 /qa 보드나 건너뛴 사유를 요구합니다.

### 동작 변경

- **deploy 단계에서 화면·동작이 바뀐 런은 `/qa` 증거 없이 done이 되지 않습니다** — `merge_policy.verify`에 `qa`를 적지 않았어도 개인 단계가 `deploy`면 들어갑니다. 화면·동작 검증이 돌지 않은 런과 `merge` 단계 런은 예전과 같습니다. (#1317)
  요약: deploy 단계 UI·동작 변경 런은 /qa 확인 뒤 완료됩니다.
