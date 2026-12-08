### 새 기능

- handsfree 읽어 주기를 macOS `say` 대신 다른 명령으로 낼 수 있다. `~/.ai-harness/handsfree/config.json` 의 `tts_command` 에 `say` 와 같은 인자(`-v <목소리> -r <속도> <글>`)를 받는 실행 파일 경로를 적으면 그 명령으로 읽고, 읽는 중 판단과 "조용" 멈춤도 그 명령에 닿는다. 로컬 신경망 TTS 로 바꿀 때 쓴다. 비우면 지금처럼 `say` 다 (#928)
