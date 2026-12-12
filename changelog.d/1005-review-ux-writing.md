### 새 기능
- feature·bug-fix 런의 review가 UX 라이팅 규칙(`ux_writing` 또는 `.ai-harness/docs/ux-writing.md`)이 있는 화면 없는 저장소에서 diff의 사용자 문구(API 오류·검증 메시지·푸시·메일 등)를 `ux-writing-lint.py`로 점검해 결정적 위반을 blocking finding으로, 결과(또는 미채점)를 PR 본문 `## UX 라이팅 점검`에 남깁니다. 규칙 문서의 `## 검사 대상 경로` 절로 대상 파일을 좁힐 수 있습니다. (#1005)
