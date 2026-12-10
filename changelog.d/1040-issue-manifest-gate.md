### 동작 변경

- issue PR 자동 병합 관문이 `.ai-harness/harness.json` 변경을 sync PR과 같은 함수로 판정합니다. `managed_files`·`harness_version` 밖 정책이 그대로이고, 바뀌거나 새로 생긴 관리 항목이 같은 PR이 바꾼 파일의 것이고, 지운 항목이 없고, 파일 모드가 100644이고, 바뀐 항목의 기록 해시가 head 파일과 같으면 통과합니다. 이제 `harness_version`만 바뀌거나 같은 PR이 만든 파일의 항목이 추가돼도 통과하고, 거부 사유는 `protected_path:.ai-harness/harness.json` 대신 `manifest_policy_changed`·`manifest_hash_changed_without_file:<경로>`·`manifest_entry_removed`·`bad_mode:<모드>:.ai-harness/harness.json`·`manifest_hash_mismatch:<경로>`로 남습니다. manifest는 PR의 분기점과 비교하므로, 기준 브랜치보다 뒤처진 PR도 내용 판정을 통과한 뒤 브랜치 갱신과 재판정을 거칩니다. (#1040)
