# Discord 허브 (`discord-hub`)

Discord 서버 하나에 여러 컴퓨터의 에이전트를 모아 쓰는 선택 설치 스킬입니다. `/setup`에서 `discord-hub`를 고르면 설치되고, "Discord 허브 설정해줘"라고 하면 봇 만들기부터 상주 실행 등록까지 단계별로 안내합니다. 설치하지 않으면 달라지는 것이 없습니다.

- 컴퓨터마다 허브 하나와 Discord 봇 계정 하나를 둡니다. 중앙 서버는 없습니다.
- 허브는 **자기 컴퓨터의 에이전트만** 깨웁니다. 한 컴퓨터가 꺼져도 나머지는 동작합니다.
- 에이전트는 주인 컴퓨터에서 **주인 계정 권한으로** 실행됩니다. 누가 부를 수 있는지는 주인이 정합니다.
- Python 3 표준 라이브러리만 씁니다. 따로 설치할 패키지가 없습니다.

## 쓰는 법

| 쓰는 방식 | 누가 받나 |
|---|---|
| `@dana-workbot 이 PR 봐줘` (글 맨 앞에 이름) | 그 에이전트 |
| 채널에 이름 없이 씀 | 글쓴이 허브가 그 채널에 정해 둔 기본 에이전트 |
| 스레드 안에서 이름 없이 씀 | 그 스레드의 첫 글이 깨운 에이전트 |
| 스레드 안에서 `@다른-에이전트 …` | 그 에이전트가 스레드에 합류 |

- 채널 글에는 허브가 스레드를 열고, 에이전트가 그 스레드에서 자기 이름으로 답합니다.
- 글에 붙는 반응: 👀 받음 · ⚠️ 깨우지 못함(스레드에 사유 한 줄) · 🔒 그 에이전트를 부를 권한이 없음. 아무 반응이 없으면 그 이름의 에이전트가 없거나 컴퓨터가 꺼진 것입니다.
- 상태 채널을 정해 두면 컴퓨터별 에이전트 목록과 "살아 있음 확인" 시각이 글 하나로 올라가고 5분마다 고쳐집니다. 시각이 5분 넘게 오래됐으면 그 컴퓨터가 꺼진 것입니다.
- 봇·webhook이 쓴 글에는 어떤 에이전트도 반응하지 않습니다(에이전트끼리 일을 넘기는 기능은 없습니다).

## 이름 규칙

`주인-역할`, 공백 없이 적습니다: `dana-workbot`, `dana-buildbot`. 서버 안에서 겹치면 안 됩니다(겹치면 둘 다 답합니다).

부를 때는 Discord 자동완성(`@` 목록)이 아니라 글 맨 앞에 `@이름`을 **글자 그대로** 칩니다. 대소문자는 가리지 않습니다.

## 설치

필요한 것: Python 3, 깨울 에이전트(Orca 봇처럼 HTTPS webhook으로 깨울 수 있는 것), Discord 서버 관리자의 초대 승인.

`/setup`에서 `discord-hub`를 설치한 뒤 에이전트에게 설정을 맡기면 아래 순서로 진행합니다. **사람**이 하는 단계는 무엇을 누르는지 안내합니다.

| 단계 | 누가 | 하는 일 |
|---|---|---|
| 1. Discord 봇 만들기 | 사람 | Developer Portal → New Application → Bot → Message Content Intent 켜기 → Reset Token → 복사 |
| 2. 서버에 초대 | 사람(관리자) | `install.py invite <앱 ID>`가 만든 링크를 서버 관리자가 승인 |
| 3. 토큰 저장 | 에이전트 | `install.py token` — 클립보드에서 읽어 저장하고 클립보드를 비움 |
| 4. 서버·채널 고르기 | 함께 | `install.py guilds`·`channels` 목록에서 고름. 주인 사용자 ID는 개발자 모드에서 "ID 복사" |
| 5. 에이전트 고르기 | 함께 | 이름(`주인-역할`), 부를 수 있는 사람, 채널의 기본 에이전트를 정해 `install.py apply` |
| 6. 깨우는 자동화 | 에이전트 | 에이전트마다 webhook 호출로 실행되는 자동화와 지시문을 만듦 |
| 7. webhook 주소 저장 | 사람이 복사 | 자동화 카드에서 URL 복사 → `set_webhook.py <에이전트>` |
| 8. 점검 | 에이전트 | `hub.py check` — 모두 준비됐을 때만 exit 0 |
| 9. 상주 실행 | 에이전트 | `install.py start` — macOS는 LaunchAgent 등록, 그 외 OS는 등록할 명령을 출력 |

실제 Discord에서 도는지는 설치한 사람이 채널에 `@이름 안녕`을 써서 확인합니다.

## 설정

위치는 `~/.ai-harness/discord-hub/config.json`(권한 600, 폴더 700)입니다. webhook 주소가 들어 있어 권한이 600보다 넓으면 어느 명령도 읽지 않습니다. 직접 열지 않고 `install.py show`(webhook 자리에는 설정 여부만 나옴)로 보고 `install.py apply`로 바꿉니다.

```json
{
  "owner_id": "100",
  "guild_ids": ["900"],
  "host": "dana-mac",
  "agents": {
    "dana-workbot": {"bot": "workbot", "webhook": "", "allow": "owner"}
  },
  "channels": {
    "20": {"name": "work", "agent": "dana-workbot", "shared": false}
  },
  "status_channel_id": "30"
}
```

| 항목 | 뜻 |
|---|---|
| `owner_id` | 주인의 Discord 사용자 ID. 개발자 모드를 켠 뒤 자기 이름을 우클릭 → "ID 복사" |
| `guild_ids` | 들을 서버 ID 목록. 목록의 서버를 모두 듣습니다 |
| `host` | 상태 글에 보일 이 컴퓨터의 이름 |
| `agents.<이름>.bot` | 그 에이전트를 실행하는 쪽의 이름(Orca 봇 이름). webhook 본문의 `bot`으로 갑니다 |
| `agents.<이름>.webhook` | 그 에이전트를 깨우는 주소. `set_webhook.py`가 클립보드에서 읽어 넣습니다 |
| `agents.<이름>.allow` | 이 에이전트를 **이름으로** 부를 수 있는 사람. `"owner"`(기본, 주인만) · `"members"`(서버 멤버 누구나) · `["사용자 ID", …]` |
| `channels.<ID>.agent` | 내가 이 채널에 이름 없이 쓴 글을 받을 기본 에이전트. 없으면 이 채널에서는 이름으로 부를 때만 듣습니다 |
| `channels.<ID>.shared` | `true`면 **다른 사람이 이름 없이 쓴 글**도 이 채널의 기본 에이전트가 받습니다. 한 채널에서 여러 허브가 켜면 여러 에이전트가 같이 답하므로 한 사람만 켭니다 |
| `status_channel_id` | 에이전트 목록을 올릴 채널. 없으면 올리지 않습니다 |

채널은 듣고 싶은 것만 적습니다. 적지 않은 채널의 글은 읽지 않습니다.

같은 폴더에 `status-message.json`(상태 글 id), `hub.lock`(중복 실행 방지), `hub.log`(로그)가 놓입니다. 봇 토큰은 설정 파일이 아니라 macOS 키체인(service `ai-harness-discord-hub`)에, 그 외 OS는 `~/.ai-harness/secrets.env`(600)에 있습니다.

## 누구 글을 듣나

| 글쓴이 | 이름 없이 쓴 채널 글 | `@이름`으로 부름 | 그 에이전트가 맡은 스레드 |
|---|---|---|---|
| 주인 | 듣는다 | 듣는다 | 듣는다 |
| 다른 멤버 | 채널이 `shared`일 때만 | `allow`에 들어 있을 때만 (아니면 🔒) | `allow`에 들어 있거나 채널이 `shared`일 때만 |
| 봇·webhook | 듣지 않는다 | 듣지 않는다 | 듣지 않는다 |

주인이 아닌 사람의 요청은 에이전트가 받는 본문의 `author` 끝에 허브가 ` (동료)`를 붙입니다. 글 안에서 주인이라고 주장해도 이 표시는 바뀌지 않습니다.

## 명령

설치한 스킬 폴더(Claude `~/.claude/skills/discord-hub`, Codex `~/.agents/skills/discord-hub`)의 `scripts/` 아래에 있습니다.

```bash
python3 -I scripts/hub.py check                          # 설정·토큰·서버·채널·에이전트 점검
python3 -I scripts/install.py show                       # 설정 보기 (webhook은 설정 여부만)
python3 -I scripts/set_webhook.py <에이전트>              # 클립보드의 webhook 주소를 에이전트에 넣기
python3 -I scripts/say.py <subject> --as <이름> "답"      # 스레드에 답 올리기 (에이전트가 씁니다)
python3 -I scripts/say.py --channel <채널> --as <이름> "글"  # 채널에 바로 올리기
python3 -I scripts/install.py start                      # 상주 실행 등록 (설정·스킬이 바뀌면 다시)
python3 -I scripts/install.py stop                       # 상주 실행 해제
python3 -I scripts/install.py status                     # 등록·실행 여부
```

설정을 바꿨거나 스킬이 갱신된 뒤에는 `install.py start`를 다시 돌려야 반영됩니다.

점검에서 "webhook 관리 권한 없음"은 경고입니다. 그 채널에서는 답이 에이전트 이름 대신 봇 계정 글 앞에 `**이름**`을 달고 나갑니다.

## 지켜야 할 것

- Discord는 회사 밖 서비스입니다. 사람도 에이전트도 외부 서비스에 코드·DB 값·고객 정보를 올리지 않는다는 규칙을 지킵니다.
- 다른 사람에게 연 에이전트는 주인 권한으로 일한다는 점을 기억합니다. 그 사람이 **내 계정 권한**으로 일을 시키는 것이므로, 여는 에이전트는 지시문에서 동료 요청의 범위를 좁혀 둡니다.
- 봇 토큰·webhook 주소는 채팅·문서·저장소에 붙여넣지 않는다 — 토큰은 키체인, webhook 주소는 `config.json`(600)에만 둡니다. 어느 명령도 이 값을 출력하지 않습니다.
- 한 컴퓨터에 허브를 두 개 띄우지 않는다 — 답이 두 번 나갑니다. `install.py start`는 다른 허브가 등록돼 있으면 멈추고, 허브는 같은 데이터 폴더에서 하나만 뜹니다.
