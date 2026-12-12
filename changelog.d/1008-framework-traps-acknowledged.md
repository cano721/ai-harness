### 새 기능

- manifest에 `framework_traps.acknowledged: [{id, reason}]`로 의도된 구성인 프레임워크 함정을 인정 기록하면 `--sync` 계획이 그 함정을 다시 제안하지 않고 `acknowledged_traps`에 사유와 함께 보고합니다. 없는 id·빈 사유는 `harness-manifest.sh validate`가 거부합니다 (#1008)
