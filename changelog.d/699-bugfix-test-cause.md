### 버그 수정

- bug-fix 러너: Brief가 원인 위치를 `tests`로 적고 regression 노드가 `tests/**` 안만 바꿨으면, fix 노드가 아무것도 바꾸지 않아도 `fix changed nothing`으로 끝내지 않고 verify로 넘어갑니다(progress.log·state에 `fix skipped: cause fixed in regression`). bug-fix Brief에 필수 필드 `cause_location`(`production`|`tests`)이 추가됩니다. (#699)
