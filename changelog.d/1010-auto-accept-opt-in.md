### 새 기능

- 그래프 러너: 저장소 manifest의 `baseline.accept_repair_scope`(기본 꺼짐)를 켜면 repair 중 resume에서 바뀐 파일이 모두 repair 범위 안이고 HEAD 이동·러너 밖 git 작업 흔적이 없을 때 기준점 변경을 자동 수용하고, `ui_review.accept_substitute`(예: `storybook`, 기본 꺼짐)를 켜면 그 종류의 대체 렌더가 차이 0일 때 `ui_unverified` 대신 publish하며 PR 본문에 "실제 앱 미검증 범위"를 적습니다. 수용 규칙은 state·progress.log·최종 보고에 남습니다. (#1010)
