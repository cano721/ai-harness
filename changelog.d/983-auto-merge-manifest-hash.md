### 동작 변경
- 자동 병합(issue PR): 생성물 사본과 그 `.ai-harness/harness.json`의 `managed_files` 해시(`content_sha256`·`template_version`)만 함께 고친 PR은 더 이상 `protected_path:.ai-harness/harness.json`으로 막지 않습니다. 기록 해시가 head 파일과 다르면 `manifest_hash_mismatch:<경로>`로 사람에게 넘기고, 항목 추가·삭제나 `managed_files` 밖 키(`merge_policy`·`git_policy`·`edit_guard`·`harness_version` 등) 변경, 깨진 JSON은 지금처럼 막습니다. (#983)
