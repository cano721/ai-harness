### 버그 수정

- 끝난 실행(`done` 등)에서 저장소가 바뀐 뒤 `resume`해도 실행 상태를 `baseline_changed`로 덮어쓰지 않는다. 불일치는 `baseline_warning`으로 남기고 새 실행을 안내한다. 보드에도 완료로 남는다. (#416)
- 저장소가 바뀌어 `approve`가 막혀도 실행이 승인 대기 상태로 남아, 변경을 되돌리고 다시 `approve`하거나 `resume --accept-changes`로 이어 갈 수 있다. (#416)
