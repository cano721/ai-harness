### 버그 수정
- feature 러너: deliver 세션이 끝난 직후 받은 revise를 수락(exit 0)하고도 버리고 옛 Brief로 publish하던 문제를 고쳤습니다. 수락한 요청은 Brief로 돌아가고, 반영할 수 없으면 revise가 exit 2와 'not applied'로 알립니다. review에 들어설 때 반영되지 않은 요청이 남아 있으면 리뷰·publish 없이 멈추고 그 피드백을 남깁니다. (#966)
