### 새 기능

- **계정 전환 뒤 'auto mode를 기본으로?' 창 막기** — 계정 자동 전환이 켜져 있으면 실행기가 `~/.claude.json`과 계정 폴더마다 `.claude.json`에 권유 창을 본 것으로 표시하는 키를 넣고, 자체 계정 등록 때도 넣습니다. 기본 권한 모드는 바꾸지 않습니다. `HM_ACCOUNT_SWITCH_AUTO_NOTICE=0`으로 끄고 `account_switch.py notice off`로 되돌립니다. (#1103)
