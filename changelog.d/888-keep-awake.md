### 새 기능

- **macOS에서 러너가 도는 동안 노트북을 덮어도 잠들지 않게 할 수 있다** — `/ai-harness:setup`의 keep-awake를 고르면 러너가 하나라도 도는 동안 `pmset -a disablesleep 1`을 걸고, 러너가 모두 끝나거나 배터리 20% 미만·과열이면 자동으로 되돌리며, 재부팅 뒤 로그인하면 남은 설정을 정리합니다. sudoers에는 `pmset -a disablesleep 0|1` 두 명령만 허용하고 제거는 `setup.sh keep-awake remove`입니다. 고르지 않으면 아무것도 설치되지 않으며 Linux·Windows는 지원하지 않습니다. (#888)
