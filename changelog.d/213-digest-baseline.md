### 새 기능

- **설치 전 30일 세션을 한 번에 LLM 정리할 수 있습니다** — `digest.sh baseline`이 설치일 전 N일(기본 30) 세션의 정리 대상 수와 비용 상한을 먼저 보여 주고, `--yes`를 붙이면 일일 상한과 별도인 상한(`--max`, 기본 `HM_DIGEST_BASELINE_MAX`=50)까지 정리합니다. `/harness-impact`는 설치 전 정리된 세션이 없을 때(`no_baseline_digests`) 이 추정을 보여 주고 확인을 받은 뒤에만 실행합니다. transcript 보관 기간(기본 30일)이 지나기 전에 설치 전 비교 근거를 남길 수 있습니다. (#213)
