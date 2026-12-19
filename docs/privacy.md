# 개인정보 처리 안내 — 보드 '내 일정'

ai-harness 보드의 '내 일정' 화면이 무엇을 읽고 어디에 두는지 적습니다. 이 기능은 사용자가 연결할 때만 동작합니다.

## 읽는 데이터

- **구글 캘린더**: 일정 읽기만 합니다. 요청하는 권한(scope)은 `https://www.googleapis.com/auth/calendar.readonly` 하나입니다. 일정을 만들거나 고치거나 지우지 않습니다.
  - 읽는 범위: 연결한 계정마다 구글 캘린더에서 "표시"로 고른 캘린더의 오늘 0시부터 7일 동안의 일정(제목·시작·끝·캘린더 이름·일정 링크).
  - 계정 구분: 연결할 때 그 계정의 기본 캘린더 주소(보통 구글 계정 이메일)를 읽어 계정 이름으로 씁니다. 같은 권한 안에서 읽으며 다른 프로필 정보는 요청하지 않습니다.
- **Jira**: 이슈 읽기만 합니다. 이슈를 만들거나 상태를 바꾸거나 댓글을 쓰지 않습니다 — 보드의 [완료]는 보드에서만 숨깁니다.
  - 읽는 범위: 나에게 배정된(설정에서 '지켜보는 이슈 포함'을 켜면 지켜보는 이슈도) 완료되지 않은 이슈의 키·요약·상태·우선순위·프로젝트·기한·만든 시각·보고자 이름과 배정 이슈의 스프린트(이름·상태·종료일), 최대 500건. 스프린트 필드를 찾기 위한 필드 목록과 설정 화면의 프로젝트 선택지를 위해 볼 수 있는 프로젝트 목록(키·이름, 최대 200개)도 읽습니다.
  - 인증: `/ai-harness:setup`으로 넣은 `JIRA_BASE_URL`·`ATLASSIAN_USER`·`ATLASSIAN_API_TOKEN`을 Claude `~/.claude/settings.json`의 `env` 또는 `~/.ai-harness/secrets.env`에서 읽어 Basic 인증 헤더로만 보냅니다. 토큰을 보드 데이터·로그·명령 인자에 복사하지 않습니다.
- **스킬이 제공하는 어댑터**: 사용자가 [연결]을 누른 어댑터가 내는 항목(제목·시각·링크·짧은 설명)만 받습니다. 어댑터가 외부 서비스에서 무엇을 읽는지는 그 어댑터를 제공한 스킬이 정합니다.
- **직접 적은 할 일**: 보드 입력 칸이나 `board.sh todo`로 적은 내용.

## 저장 위치

모두 이 PC의 `~/.ai-harness` 아래에 두고, 파일 권한은 소유자만 읽고 쓰는 600입니다.

| 파일 | 내용 |
|---|---|
| `~/.ai-harness/google-oauth-client.json` | (선택) 사용자가 직접 만든 OAuth 클라이언트. 있으면 공용 클라이언트 대신 씁니다 |
| `~/.ai-harness/board/agenda/google-accounts/<계정>.json` | 계정별 구글 접근·갱신 토큰(폴더 700) |
| `~/.ai-harness/board/agenda/jira-settings.json` | Jira 소스 설정(고른 프로젝트 키·지켜보는 이슈 포함 여부). 토큰은 여기 두지 않습니다 |
| `~/.ai-harness/board/agenda/sources.json` | 어느 소스를 연결했는지 |
| `~/.ai-harness/board/agenda/cache/<소스>.json` | 마지막으로 가져온 항목 |
| `~/.ai-harness/board/agenda/done.json` | 보드에서만 완료로 표시한 항목 |
| `~/.ai-harness/board/agenda/todos.json` | 직접 적은 할 일(기한 포함). 보드 [삭제]나 `board.sh todo delete`로 지우면 이 파일과 완료함에서 빠집니다 |
| `~/.ai-harness/board/agenda/brief.json` | 정기 작업이 남긴 마지막 아침 요약 글 |
| `~/.ai-harness/board/agenda/completed.json` | 완료함: 최근 7일 동안 완료한 항목의 제목·출처·링크·완료 시각(본문은 남기지 않음). 7일이 지난 줄은 읽고 쓸 때 지우고, 다시 열면 그 줄을 지웁니다 |

일정·메시지 내용은 하네스 자동 개선(harvest)이나 사용 지표 수집 대상이 아닙니다.

## Claude 계정 자동 전환(하네스 설정 > 개인)

보드 '하네스 설정 > 개인'에서 계정 자동 전환을 저장하면 아래를 이 PC에만 둡니다. 외부로 보내지 않습니다.

| 파일 | 내용 |
|---|---|
| `~/.ai-harness/account-switch.json` | 켜기 여부, 기본·보조 계정의 이메일(없으면 Orca 라벨), 임계값. Orca 계정 ID는 저장하지 않습니다(권한 600) |
| `~/.ai-harness/account-switch/state.json` | 마지막 전환 시각, 미루기 시작 시각, 전환 id, 재개 대상(전환 때 작업 중이던 세션)과 재개를 보낸 Orca 터미널 핸들, 지난 실행의 현재 계정 ID(직접 전환 감지용)와 직접 전환을 감지한 시각, 기본 계정의 마지막 리셋 시각, 마지막으로 계정을 선택한 시각, 계정 ID별 한도 오류 시각과 리셋 시각(`limit_hits`, 오류 원문은 남기지 않습니다), 계정 ID별 사용량을 못 읽기 시작한 시각(`unknown_since`)과 후보에서 뺀 시각·사유·계정 폴더(`excluded`), 옮긴 위임 세션 기록(`bg_moves`: 런 id·새 세션 id·세션 이름·작업 폴더·시각, 최근 50개. 옮기는 중이거나 다시 옮길 런은 원래 세션 id·옛 계정과 옮겨 갈 계정의 폴더·런 상태 표시(상태와 러너 pid·시작 시각 또는 멈춘 시각·사유)도), 옮기지 못한 사유(`bg_skips`: 런 id별 사유. 옮기거나 런 폴더가 없어지면 지움), 다시 띄우기 기록(`relaunch`: 전환 id·다시 띄운 세션 id·세션 id별 건너뜀 사유·호스트 미지원 여부)(권한 600) |
| `~/.ai-harness/account-switch/history.jsonl` | 최근 전환·재개·건너뜀 이력(최대 200줄). 계정은 라벨, 라벨이 없으면 이메일 앞부분을 가린 형태(`a***@example.com`)로만 남깁니다. 위임 세션을 옮기면 세션 이름·런 id·멈춘 노드·새 세션 id도 남깁니다. 쉬는 대화형 세션을 다시 띄우면 Orca 터미널 핸들과 결과·사유를 남깁니다 |
| `~/.ai-harness/account-switch/owner-watch.json` | 확인 창 감시의 처리 기록(전환 id·터미널 핸들별 결과·시도 횟수). 처리에 실패한 터미널은 첫 실패와 마지막 시도 때 화면 끝부분(마지막 20줄, 최대 2000자)을 남깁니다 — 대화 내용이 섞일 수 있어 보드에는 보이지 않습니다(권한 600) |
| `~/.claude/settings.json`, 계정 폴더마다 `settings.json` | '다른 계정 세션' 확인 창 끄기를 켰을 때만 `env`에 `CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG: "1"` 하나를 넣습니다. 다른 키와 형식은 그대로 두고, 끄면 이 키만 지웁니다 |
| `~/.claude.json`, 계정 폴더마다 `.claude.json` | 자동 전환이 켜져 있거나 자체 계정을 등록하면 'auto mode를 기본으로?' 권유 창을 본 것으로 표시하는 `hasSeenAutoDefaultNotice`·`autoDefaultNoticeOnAccount`·`hasSeenAutoDefaultNudge`를 `true`로 넣습니다(기본 권한 모드는 바꾸지 않음). 다른 키와 형식은 그대로 둡니다. `HM_ACCOUNT_SWITCH_AUTO_NOTICE=0`으로 끄고 `account_switch.py notice off`로 앞의 두 키를 지웁니다 |

Orca를 쓰면 계정 목록과 사용량은 실행할 때마다 Orca(`orca account list`)에서 읽고 저장하지 않습니다. 작업 중인 세션은 `claude agents --json`으로 이 PC에서 확인하며, 그 결과도 저장하지 않습니다.

Orca 없이 자체 계정 제공자(`scripts/account-local.sh install`)를 쓰면 아래도 이 PC에만 둡니다. 외부로 보내지 않습니다.

| 파일 | 내용 |
|---|---|
| `~/.ai-harness/account-local/accounts.json` | 등록한 계정의 이름·폴더 이름·대화 기록 공유 여부·등록 시각(권한 600) |
| `~/.ai-harness/account-local/current.json` | 새로 띄우는 claude가 쓸 계정의 폴더 이름(권한 600) |
| `~/.ai-harness/account-local/homes/<이름>/` | 계정마다 쓰는 Claude 설정 폴더. 로그인 자격 증명과 대화 기록은 Claude Code가 이 안에 둡니다. 해제해도 지우지 않습니다 |
| `~/.ai-harness/account-local/usage/<이름>.json` | 상태 표시줄 기록기가 남긴 사용량: 5시간·주간 창별 사용률(%)과 리셋 시각, 기록 시각만. 등록한 계정 폴더에서 뜬 세션일 때만 계정 폴더별로 덮어씁니다(권한 600). 상태 표시줄 입력의 다른 내용(모델·작업 폴더·세션 id 등)은 남기지 않습니다 |
| `~/.ai-harness/account-local/statusline.orig` | 설치 전 상태 표시줄 명령(제거 때 되돌리는 용도) |

폴더별 계정 고정(`scripts/account-pin.sh install`, 보드 하네스 설정 > 개인)을 쓰면 아래도 이 PC에만 둡니다. 외부로 보내지 않습니다.

| 파일 | 내용 |
|---|---|
| `~/.ai-harness/account-pin.json` | 켜기 여부, 규칙(폴더 실경로와 계정 이메일, 없으면 라벨). 계정 ID는 저장하지 않습니다(권한 600) |
| `~/.ai-harness/account-pin/homes.tsv` | shim이 읽는 캐시: 풀린 규칙의 폴더와 계정 폴더 경로(권한 600). 끄면 지웁니다 |
| `~/.ai-harness/account-pin/groups.tsv` | shim이 읽는 캐시: 계정 묶음 규칙의 폴더와 구성원 계정 폴더 경로(권한 600). 끄면 지웁니다 |
| `~/.ai-harness/account-pin/fallback.tsv` | shim이 읽는 캐시: 묶음에서 사용량 기준으로 고를 계정이 없어 대체 계정으로 넣은 규칙 폴더(권한 600). 끄면 지웁니다 |
| `~/.ai-harness/account-pin/blocked.tsv` | shim이 읽는 캐시: 규칙 계정을 쓸 수 없는(찾지 못함·다시 로그인 필요) 규칙 폴더와 그 상태(권한 600). shim은 이 폴더에서 claude를 실행하지 않습니다. 규칙이 풀리거나 끄면 지웁니다 |
| `~/.ai-harness/account-pin/outside.json` | 안내 기록(권한 600). 쓸 수 없는 고정 규칙이 있으면 `kind: "unusable"`과 그 규칙 폴더·시각, 그 밖에는 활성 계정이 묶음 밖으로 직접 바뀐 것을 자동 전환기가 감지한 계정 라벨(없으면 앞부분을 가린 이메일)과 시각. 규칙이 풀리거나 묶음 안으로 돌아오거나 끄면 지웁니다 |
| `~/.ai-harness/account-pin/rc.state` | 덧붙인 셸 rc 경로와 구분 개행·새로 만든 rc 여부(제거 때 되돌리는 용도) |

## 보내는 곳

- 중개 서버가 없습니다. 보드는 구글 API와 사용자의 Jira 사이트(`JIRA_BASE_URL`)에 이 PC에서 바로 요청하고, 구글 토큰 교환도 이 PC에서 합니다.
- 플러그인에는 공용 데스크톱 OAuth 클라이언트(`scripts/board/agenda/google/client.json`)가 들어 있습니다. 데스크톱 앱의 client secret은 구글도 앱 안에 넣어 배포하는 값으로 보고 기밀로 다루지 않습니다. 대신 연결할 때마다 PKCE(일회용 확인 값)와 state 확인, 사용자의 직접 동의를 거치므로, 이 클라이언트 값만으로는 누구의 일정도 읽을 수 없습니다. 공용 클라이언트를 만든 쪽(저장소 관리자)도 토큰과 일정을 받지 않습니다 — 토큰은 이 PC에만 있습니다.
- 자기 Google Cloud 프로젝트의 클라이언트를 쓰려면 `~/.ai-harness/google-oauth-client.json`에 둡니다(`/ai-harness:setup` 8-4).
- 읽은 데이터를 제3자에게 보내지 않습니다. 보드 화면은 이 PC(127.0.0.1)에서만 열립니다.

## 연결 끊기와 토큰 폐기

- 보드 '내 일정' 머리의 [⚙ 연결]에서 계정의 [끊기]를 누르면 그 계정의 토큰 파일을 지우고, 구글에 권한 철회(revoke)를 한 번 요청합니다. 네트워크가 없어 철회 요청이 실패해도 로컬 토큰은 지워집니다. 마지막 계정을 끊으면 구글 캘린더 연결도 끊깁니다.
- 구글 쪽에서 직접 끊으려면 Google 계정 → 보안 → "타사 앱 및 서비스"(타사 액세스)에서 ai-harness 보드 앱의 액세스를 해제합니다.
- 남은 파일을 모두 지우려면 위 표의 파일을 삭제합니다.

## 문의

질문이나 문제는 이 저장소의 GitHub 이슈로 남겨 주세요.
