### 버그 수정

- 창 앱·launchd로 띄운 보드가 `~/.claude/settings.json` env에만 있는 Bitbucket 자격증명(`ATLASSIAN_USER`·`BITBUCKET_API_TOKEN`)을 읽지 못해 병합된 sync PR 카드가 '검토할 것'에 남던 문제를 고쳤습니다. (#756)
