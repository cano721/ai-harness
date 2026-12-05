# UI

ai-harness가 사용자에게 보여 주는 화면은 서버나 빌드 없이 열리는 **단일 HTML 화면**이다. 실측한 사실만 적는다. `ui_review` 노드와 `ui-review`·`design-audit` Skill이 런타임에 읽는다.

## 화면

| 화면 | 원본 | 여는 법 | 렌더 대상 |
|---|---|---|---|
| Harness Board (작업 현황·내 일정·하네스 동작(이슈 감시 구역)·하네스 설정(하네스 동작의 이슈 감시 묶음)·하네스 효과·레퍼런스 보드·자동 수정·하네스 안내) | `scripts/board/template.html` (서버 `scripts/board/board-server.py`) | 아래 "보드를 격리해 띄우기" | `webkit` — 사용자는 macOS 창 앱 Harness Board.app(WKWebView)으로 본다 |
| 하네스 효과 리포트 | `skills/harness-impact/report-template.html` | `scripts/impact.sh`가 데이터를 넣어 만든 HTML 파일을 브라우저로 연다 | `chromium` — 일반 브라우저로 여는 HTML |
| 기준 화면 (디자인 시스템 예시) | `docs/design-system/reference.html` | 파일을 바로 연다(`file://`). `?theme=light|dark`, `?drawer=1`로 상태를 고정한다 | `chromium` — 일반 브라우저로 여는 파일. 공용 부품은 보드(`webkit`)에서 따로 본다 |

## 보드를 격리해 띄우기

검토는 사용자의 보드(기본 포트 8765, `~/.ai-harness`)를 건드리지 않는다. 데이터 디렉터리와 포트를 따로 준다.

```bash
export HARNESS_METRICS_DIR="$(mktemp -d)" BOARD_PORT=<비어 있는 포트> BOARD_NO_BROWSER=1 BOARD_IDLE_EXIT=0
bash scripts/board/board.sh open      # 주소(토큰 포함)를 출력한다
bash scripts/board/board.sh status    # running·url
bash scripts/board/board.sh stop      # 끝나면 반드시 끈다 (같은 환경 변수로)
```

- 격리·시험 보드를 사람(사용자)에게 보여 줄 때는 `bash scripts/board/board.sh view "<open이 낸 url>"`만 쓴다(#677). macOS 창 앱(`Harness Board.app`, `kind=window`)이 `Harness Board — 시험용 :<포트>` 제목의 별도 창으로 띄우고, 사용자 보드 창·서버는 그대로 둔다. 격리 보드 주소는 브라우저로 열지 않는다(사용자 브라우저 `open <url>`·ego·Chrome 등) — 사용자가 진짜 보드로 착각한다. 주소는 `http://127.0.0.1|localhost:<포트>/…`만 받는다(아니면 exit 2).
- `view`는 서버를 켜거나 끄지 않는다. 시험용 창을 닫아도 격리 서버는 남으므로 위 `stop`으로 끈다. 격리 서버가 꺼지면 그 시험용 창만 몇 초 안에 닫힌다.
- 창 앱이 없거나(미설치·애플릿·macOS 아님) 플러그인보다 낡았으면 `view`는 브라우저를 열지 않고 주소와 설치 안내(`board.sh launcher install`, 낡았으면 사용자 보드를 한 번 열면 다시 만들어짐)만 stderr에 내고 exit 1이다. 격리 환경에서는 창 앱을 다시 만들지 않는다.
- 기계 확인(렌더·캡처·조작)은 지금처럼 헤드리스 Playwright로 한다. `view`는 사람에게 보이는 용도다.

- 로그인·시드 없음. 빈 데이터 디렉터리면 각 화면이 빈 상태로 그려진다. 항목이 있는 상태를 보려면 데이터 디렉터리에 `events/*.jsonl` 등을 넣는다(`tests/run.sh`의 보드 블록이 만드는 형태).
- 보드 서버가 쓰는 것(`board/server.json`·로그)은 `HARNESS_METRICS_DIR` 아래에만 생긴다. 저장소에는 아무것도 쓰지 않는다.
- 화면 쿼리 `?theme=light|dark`로 테마를 고정할 수 있다(보드·기준 화면).
- 보드를 처음 연 브라우저(localStorage `hb-view`·`hb-tab`·`hb-stab`이 모두 없음)는 하네스 안내 화면으로 시작한다. 다른 화면을 검토하려면 사이드바에서 고르거나 이미 쓰던 프로필을 쓴다. 보드 주소에 `&view=guide`를 붙이면 안내 화면이 바로 열린다.
- 안내 화면 맨 위의 "바뀐 것" 패널(#439)은 데이터 디렉터리의 `board/version-seen.json`이 현재 플러그인 버전보다 낮을 때만 보인다. 빈 데이터 디렉터리는 처음 읽을 때 현재 버전으로 기록되므로, 패널을 보려면 보드를 열기 전에 `{"seen":"0.80.0"}`처럼 낮은 버전을 써 둔다. "확인했습니다"를 누르면 그 파일이 바뀌므로 다시 보려면 파일을 되돌린다. 다른 CHANGELOG로 보려면 `HM_PLUGIN_ROOT`에 `CHANGELOG.md`와 `.claude-plugin/plugin.json`이 든 폴더를 준다(테스트 fixture `tests/fixtures/changelog`). 릴리스 이력(#457)은 확인 상태와 무관하게 늘 보인다. `changelog.d/` 조각과 `## Unreleased` 항목은 이력에 나오지 않으므로, 작업 중인 항목과 캡처를 보려면 저장소의 `CHANGELOG.md`·`changelog.d/`·`.claude-plugin/`·`.codex-plugin/`·`release.json`·`assets/release-notes/`를 임시 폴더에 복사하고 `scripts/release-prep.sh <다음버전> --root <복사본>`을 돌려 버전 절을 만든 뒤 그 폴더를 `HM_PLUGIN_ROOT`로 준다. CHANGELOG에 넣을 화면 캡처는 이 격리 보드에서 Playwright로 요소 단위(`locator.screenshot`)로 찍어 `assets/release-notes/<버전>-<이름>.png`로 둔다.
- 안내 카드의 "실행"은 새 세션 양식을 열고 띄우기는 실제로 `claude`를 띄운다. 검토할 때는 가짜 `claude`(예: `tests/fixtures/board-resident/claude`)가 든 폴더를 `PATH` 앞에 두고 보드를 연다. 실행 가능 여부는 `HM_CLAUDE_SKILLS_DIR`(기본 스킬 설치 여부)와 저장소 후보 중 하네스 저장소로 정해진다. 후보는 `orca repo list --json`·`HARNESS_CLAUDE_JSON`(기본 `~/.claude.json`의 `projects` 키)·데이터 디렉터리의 알려진 저장소에서 오므로, 사용자 저장소가 섞이지 않게 하려면 가짜 `orca`(저장소 목록을 돌려주는 스크립트)를 `PATH` 앞에 두고 `HARNESS_CLAUDE_JSON`을 fixture로 바꾼다. 임시 폴더 아래 fixture 저장소는 걸러지므로 `BOARD_TEMP_ROOTS`(콜론 구분, 빈 값이면 거르지 않음)를 함께 준다. 막힌 상태를 보려면 빈 `HM_CLAUDE_SKILLS_DIR`와 빈 데이터 디렉터리로 연다.
- 내 일정(#492) 화면은 일정 소스 선언(`agenda.json`)을 플러그인 `scripts/board/agenda/*/`와 `HM_CLAUDE_SKILLS_DIR`·`HM_CODEX_SKILLS_DIR` 아래 폴더에서 찾는다. 사용자 스킬 폴더를 섞지 않으려면 둘 다 빈 임시 폴더로 주고, 가짜 소스가 필요하면 `tests/fixtures/agenda/skills/`의 폴더(`acme` 답할 것 2건·할 일 1건·연결/끊기/완료 즉시 성공, `cal` 오늘·내일 일정, `broken` 데이터 디렉터리에 `fixture-broken/fail`이 있으면 실패, `localdone` 완료 명령 없음, `slow` 시간 초과, `bad` 선언 오류, `tz` 오프셋이 섞인 같은 날 일정·종일 공유 일정(`shared`)·다음 날 일정 — 시각순 확인은 보드를 `TZ=Asia/Seoul`로 띄운다, `inbox` `created`·`from`이 있는 할 일·쌓인 할 일·기한 있는 할 일·답할 것과 `done`·`reopen`·`delete`(#637) 선언 — 데이터 디렉터리 `fixture-inbox/calls`에 호출 인자, `fixture-inbox/fail-reopen`이 있으면 reopen 실패, `fixture-inbox/fail-delete`가 있으면 delete 실패(지운 id는 `fixture-inbox/deleted`에 남아 다음 수집에서 빠진다), `pics` 첨부 이미지(`images`, #691) — 할 일 `p1` detail과 이미지 2장·`p2` 이미지만 1장, 답할 것 `p3` 이미지 4장과 svg 1장(화면에 3장), 제목을 펼쳐 썸네일과 크게 보기 대화상자(`#imgdlg`)를 본다, `applink` 앱 딥링크 `msteams:` url을 단 오늘 일정·답할 것과 `javascript:` url을 단 답할 것 — 앱 링크 버튼은 `target` 없이 '앱에서 열기', 완료함에서는 '앱에서 다시 열기'이고 javascript 항목엔 열기 버튼이 없다. 실제로 누르면 OS 프로토콜 대화상자가 뜨므로 검토에서는 DOM으로만 본다, #592, `knobs` 소스 설정(`settings`) 폼 — 위험한 여러 항목 고르기 `channels`·켜고 끄기 `digest`·위험한 켜고 끄기 `forward`·숫자 `lookback`(1~30), 현재값은 데이터 디렉터리 `fixture-knobs/values.json`(없으면 기본값), 저장 호출은 `fixture-knobs/calls`, `fixture-knobs/fail-set`이 있으면 저장 실패 #632, `badknobs` 선택지 없는 settings 선언 오류, `badenv` 소문자 `requires_env` 선언 오류 #648, `split` 업무/개인 구분(`personal`, #734) — 업무 할 일 `w1`·개인 할 일 `p1`·잘못된 값(`"yes"`, 필드만 버림) 할 일 `x1`·개인 답할 것 `r1`·`personal`을 버리는 오늘 일정 `e1`과 `delete` 선언, 호출은 데이터 디렉터리 `fixture-split/calls`, 지운 id는 `fixture-split/deleted`)를 `HM_CLAUDE_SKILLS_DIR`에 복사한다(#567). 구글 캘린더는 플러그인에 든 공용 클라이언트로 늘 [연결]이 보이고, 누르면 실제 구글 동의 화면을 연다 — 검토에서는 누르지 않는다. 플러그인 내장 Jira 소스(#648)는 `requires_env`로 키 `JIRA_BASE_URL`·`ATLASSIAN_USER`·`ATLASSIAN_API_TOKEN`을 프로세스 환경 → `HARNESS_CLAUDE_SETTINGS`의 `env` → 데이터 디렉터리 `secrets.env` 순으로 찾으므로, 보드를 `env -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN JIRA_BASE_URL=`로 띄우고 `HARNESS_CLAUDE_SETTINGS`를 fixture로 준다. env 없는 fixture면 '설정 필요'·[설정하기](`setup_prompt`가 `/ai-harness:setup`을 가리킴, 가짜 `claude` 필요)다. 연결·목록·[설정] 폼은 가짜 Jira `python3 -I tests/fixtures/agenda/fake-jira.py <상태 폴더> <포트>`를 띄우고 fixture `env`에 `JIRA_BASE_URL=http://127.0.0.1:<포트>`·`ATLASSIAN_USER=tester@example.com`·가짜 토큰을 넣어 본다 — 상태 폴더의 `issues.json`(이슈 배열, 빈 배열이면 빈 목록)·`page_size`·`status`(401·403·500 등 강제 실패)·`projects.json`(없으면 ACME·OPS)·`fields.json`(`/rest/api/3/field` 필드 배열 — gh-sprint 필드를 두면 기한 없는 이슈가 활성 스프린트 종료일을 쓴다, 없으면 404, #662)·`field_status`(필드 목록만 강제 실패)을 고치면 다음 수집에 반영되고, 받은 요청은 `requests.log`(경로·디코드한 쿼리·`auth_ok`)에 남는다. 실제 Jira 사이트는 부르지 않는다. 키를 넣은 직후 카드는 [연결], [완료]는 보드에서만 숨기며(`done.json`), [설정]의 저장값은 데이터 디렉터리 `board/agenda/jira-settings.json`이다. 계정을 여럿 잇는 소스의 화면(계정 줄·'다시 연결 필요'·[계정 추가])은 `tests/fixtures/agenda/skills/duo`(데이터 디렉터리에 `fixture-duo-ready`를 두면 연결 가능, `fixture-duo/next`에 다음 계정, `fixture-duo/expired-<계정>`으로 만료)를 복사해 본다. 소스 설정 폼(#632)은 `knobs`를 [연결]한 뒤 그 카드의 [설정]을 눌러 펼친다 — 연결하지 않은 소스·`settings`가 없는 소스(`acme`)에는 [설정]이 없다. `digest`처럼 위험하지 않은 칩은 누르면 바로 저장('저장하는 중' → 토스트)되고, `channels`에 항목을 더하거나 `forward`를 켜면 확인 대화(`confirm` 문구·빨간 [추가]/[켜기]·[취소])가 뜬다. 빼기·끄기는 대화 없이 저장된다. `lookback`에 0·31을 넣고 [저장]하면 범위 오류가 보이고 요청이 나가지 않는다. 저장 실패 토스트와 값 되돌림은 `fixture-knobs/fail-set`을 둔 채 바꿔 본다. '설정 필요' 소스의 [설정하기](#525)는 `agenda.json`에 `setup_prompt`가 있으면 실제로 보드 상주 세션(`claude --session-id`, #750)으로 설정 세션을 띄우므로 아래 스킬 탭과 같은 가짜 상주 `claude`를 `PATH` 앞에 둔다(`setup_prompt` 없는 소스는 안내 한 줄만 펼친다). 진행 줄은 상주 세션이 작업 중·답해야 함인 동안 보이고(지시문에 `ASK`를 넣으면 가짜가 질문 카드를 띄운다), 턴이 끝나면 사라지며, 세션 기록은 데이터 디렉터리의 `board/skill-sessions.json`(`agenda:<id>`)에 생긴다. 시간 초과 상태를 빨리 보려면 테스트 전용 `BOARD_AGENDA_FETCH_TIMEOUT=<초>`를 함께 준다. 연결 상태·캐시·할 일은 데이터 디렉터리의 `board/agenda/` 아래에만 생긴다. 할 일은 같은 환경 변수로 `bash scripts/board/board.sh todo add [--due YYYY-MM-DD] <내용>`으로도 넣는다(지우기는 `todo delete <id>`). 할 일·답할 것 줄의 [삭제](#637)는 hover·포커스 때 보이는 글자 버튼이고, 직접 적은 할 일과 `delete`를 선언한 소스(`inbox`)에만 있다 — `cal`의 일정, `localdone` 항목, 완료함 줄, 정적 파일로 연 보드에는 없다. 누르면 확인 대화(`adlg`: 제목 '할 일 삭제', 초점은 [취소], 확정은 빨간 [삭제], 어댑터 항목이면 '<소스 이름> 원본에서도 지워집니다')가 한 번 뜨고, 취소·Esc면 요청 없이 초점이 [삭제]로 돌아온다. 확정하면 토스트 뒤 줄이 사라지고 초점은 그 목록 제목(목록이 비면 화면 제목)으로 간다. 실패 토스트는 `fixture-inbox/fail-delete`를 둔 채 `inbox` 항목을 지워 본다. 아침 요약 카드는 `printf '...' | bash scripts/board/board.sh brief set --source 이름`으로 넣는다(오늘 받은 것만 보인다). '새로' 표시는 localStorage `hb-ag-seen`(`{항목 키: 처음 본 epoch(ms)}`, #567. 예전 배열 값은 모두 0으로 옮김) 기준이라, 첫 화면은 전부 본 것(0)으로 두고 그 뒤에 들어온 항목에만 붙는다. `created`가 없는 할 일은 이 처음 본 시각으로 '새로 맡겨진 요청'(24시간 이내)을 가르므로, 그 절을 보려면 보드를 한 번 연 뒤에 할 일을 더하거나 `created`가 있는 `inbox`를 쓴다. 완료함은 데이터 디렉터리의 `board/agenda/completed.json`(최근 7일), 쌓인 요청 [전체|요청자별]은 localStorage `hb-ag-group`(`1`=요청자별), 할 일 출처 필터(#663)는 할 일이 있는 출처가 둘 이상일 때만 답할 것 아래에 보이고 선택은 localStorage `hb-ag-source`(소스 id, `todo`=직접 적은 할 일, 빈 값=전체)다 — `acme`·`inbox`를 연결하고 `todo add`로 할 일을 넣으면 [전체|Acme 메신저|Example 요청함|할 일]이 되고, 출처를 고른 채 그 출처의 할 일을 모두 지우거나(`todo delete`) 소스를 끊으면 전체로 돌아가며 저장값이 비워진다. 업무/개인(#734)은 `split`을 연결해 본다 — `personal`인 할 일·답할 것 제목 옆에 중립 '개인' 칩이 붙고, 서버 보드에서는 detail·이미지가 없는 줄도 제목을 펼치면 [개인으로](업무 항목)/[업무로](개인 항목) 버튼만 있는 펼침 영역이 생긴다(누르면 `POST /agenda/personal` → 토스트 → 다시 그림, 실패 토스트는 보드 서버를 끈 채 눌러 본다). 정적 파일로 연 보드와 완료함 줄에는 버튼이 없고, 정적 보드는 detail·이미지가 없으면 펼침 영역도 없다. 사람이 바꾼 값은 데이터 디렉터리 `board/agenda/personal.json`(`{source: {id: bool}}`, 어댑터 값과 같아지면 지워짐)에 남는다. 개인 할 일이 1건 이상일 때만 답할 것 아래(출처 필터 다음)에 [전체|업무|개인]이 보이고 출처 필터로 거른 다음 할 일만 거른다 — 선택은 localStorage `hb-ag-personal`(`work`·`personal`, 빈 값=전체)이고, 개인 할 일을 모두 업무로 바꾸면 필터가 사라지며 저장값이 비워진다. [개인]을 고른 채 할 일을 적으면 전체로 돌아갔다는 토스트가 뜬다. 쌓인 요청 요약 줄의 `· <출처> n`은 쌓인 요청 안 출처가 둘 이상일 때만 붙는다. Jira 상태 칩·묶음(#668)은 가짜 Jira `issues.json`의 `status`에 `statusCategory: {key: "indeterminate"|"new"}`를 넣어 본다 — [전체]에서는 제목 옆 칩(진행 중은 진행 색, 할 일은 중립)만 붙고 절은 그대로, 출처 필터에서 Jira를 고르면 '진행 중 N'이 위·'할 일 N'이 아래에 오고 쌓인 요청 접힘에 Jira 항목이 다시 나오지 않는다. 펼친 설명에는 상태 이름이 없다. 머리의 [지금 가져오기]는 연결한 곳이 있을 때만 보이고 `POST /agenda/refresh-all`을 부른다 — 일부 실패 토스트는 `fixture-broken/fail`을 둔 채 `broken`을 섞어, '이미 가져오는 중' 건너뜀은 `slow`를 연결한 직후 눌러 본다(시간 초과를 빨리 보려면 `BOARD_AGENDA_FETCH_TIMEOUT`). 접힘 상태와 할 일·완료함 제목 펼침(#590)은 페이지를 새로 고치기 전까지만 남는다.
- 하네스 설정 > 하네스 동작 탭의 '보드 자동 종료'(#783) 행은 보는 사람이 없을 때 보드가 꺼지는 시간을 고른다. 선택지(10분/30분/60분/120분/끄지 않음)와 직접 입력 필드가 있고, 고르면 `POST /settings/idle-exit`로 `~/.ai-harness/config`의 `HM_BOARD_IDLE_EXIT`에 쓴다. 기본값 30분과 다르면 "기본값과 다름" 배지가 붙는다. 환경변수 `BOARD_IDLE_EXIT`가 설정돼 있으면 "환경변수 BOARD_IDLE_EXIT가 우선합니다" 안내가 보인다. 저장한 값은 다음 서버 시작부터 적용된다. `GET /settings`의 `idle_exit`는 저장값(`minutes`, 선택지·배지 기준)과 지금 서버가 쓰는 값(`active`)·덮는 환경변수(`env`)를 나눠 주고, 둘이 다르면 행에 "지금은 N분 — 다음 서버 시작부터 M분" 줄이 보인다.
- 하네스 설정 > 스킬(#494) 탭은 `scripts/setup.sh list`·`design list`로 상태를 읽으므로 스킬 폴더 `HM_CLAUDE_SKILLS_DIR`·`HM_CODEX_SKILLS_DIR`를 빈 임시 폴더로 주고(전부 미설치), 키는 `HARNESS_CLAUDE_SETTINGS`에 fixture 파일을 준다(사용자 셸에 든 `JIRA_BASE_URL` 같은 카탈로그 키는 `env -u`로 뺀다). 상태별 줄을 보려면 같은 환경 변수로 `bash scripts/setup.sh install --tool claude jira`를 돌리거나 이름이 같은 폴더를 직접 둔다(직접 둔 폴더 표시). [설치]·[설정하기]·[제거]와 저장소 사실 변경은 실제로 보드 상주 세션(`claude --session-id`, #750)을 띄우므로 가짜 상주 `claude`(`tests/fixtures/board-resident/claude` — 인자·stdin을 `BOARD_STUB_LOG`에 남기고, 지시에 `ASK`가 있으면 질문 카드를 띄우며, `BOARD_STUB_HOLD` 파일이 있는 동안 턴을 끝내지 않는다)를 `PATH` 앞에 둔다. 세션의 질문은 작업 현황의 질문 카드로 답한다. [연결 확인]은 외부 API를 부르므로 검토에서는 누르지 않거나 `JIRA_BASE_URL`을 로컬 가짜 서버로 둔다. 상태 캐시를 바로 다시 읽게 하려면 `BOARD_SKILLS_TTL=0`. 기록은 데이터 디렉터리의 `board/skill-checks.json`·`board/skill-sessions.json`에만 생긴다.
- 러너 묶음(#674)은 러너 실행 폴더 `$HARNESS_METRICS_DIR/runs/<러너>/<run_id>/state.json`에 `launched_by: {runtime: "claude", session_id: <조율 세션 sid>}`를 넣어 본다. 그 sid의 세션이 작업 목록에 있으면 조율자, 없으면 머리에 `조율자 종료됨`이 붙는다. `launched_by`가 없고 대화 기록 폴백도 없으면 하네스 동작 탭에, `{human: true}`면 작업 현황 맨 위 카드로 보인다. 같은 `runs/<러너>/` 폴더에 run을 여럿 두면 묶음 안에서 나중 run 하나로 접히고 서랍에 `지난 실행 N회`가 생긴다. `status: "user_decision"` 런 폴더에 `unresolved.json`(문자열·객체 배열)을 두면 `결정 대기` 배지와 첫 사유가 보인다.
- 이슈 감시 큐(#718) 화면(하네스 동작 탭의 '이슈 감시' 구역·결정 카드·설정 > 하네스 동작의 '이슈 감시' 묶음)은 서버 `GET /api/issue-auto`·`POST /api/issue-auto/decide`·`POST /api/issue-auto/configure`로 그려지며, fixture 모양은 `tests/board-issue.sh` 앞부분을 따른다. 진짜 이슈·실행에 답하지 않도록 모두 격리 데이터 디렉터리에서 한다.
  - 데이터: `issue-auto/state.json`(`last_tick`·`cursors`·`issues{키: {project, id, status: queued|needs-decision…, reason, title, url, queued_at, run_id, runner_dir}}`)과 `issue-auto/runs.jsonl`(`finished` 이벤트의 `outcome` `pr_opened`·`needs_decision`·`failed`와 `title`·`url`·`pr`·`duration_s`·`cost_usd`, `cursor_stalled`)을 `HARNESS_METRICS_DIR` 아래에 두고, `config`에 `HM_ISSUE_AUTO="1"`·`HM_ISSUE_AUTO_REPOS="acme"`를 적는다.
  - 라벨 설정·선행 대기(#777): queued 기록에 `priority_label`·`priority_rank`와 `waiting_on`(참조 배열)·`wait_reason`(`waiting_on:#5` 또는 `dependency_unreadable:#99`)을 넣으면 대기열 행에 우선순위 칩과 '대기: #5'·'선행 확인 실패: #99' 사유가 보인다. 저장소별 '라벨 설정'(status의 `sources[]`)은 `HM_ISSUE_AUTO_REPOS`의 저장소를 `HM_ISSUE_AUTO_REPOS_CMD`(보드는 자식 환경에서 `HM_ISSUE_*`를 빼므로 `BOARD_ISSUE_AUTO_SH` 래퍼 안에서 export)로 fixture 저장소에 연결해 그 저장소 manifest의 `issue_source`(`exclude_labels`·`priority_labels`·`state_labels`, 형식 오류 상태는 `"exclude_labels":"blocked"`)로 바꿔 본다 — `tests/board-issue.sh` 끝 블록과 같은 방식.
  - 결정 카드: 러너 실행 폴더 `$HARNESS_METRICS_DIR/runs/<repo>-<hash>/<run_id>/state.json`에 `status:"waiting_decision"`·`issue:{id,url,title}`·최근 `started_at`(또는 `presented_at`)을 두고, 같은 폴더 `decisions.json`에 open/deferred 항목(`options`·`recommended`·`depends_on`)을 둔다. 그 시각(`presented_at // finished_at // started_at`)이 `BOARD_DECISION_STALE_DAYS`(기본 7일)보다 오래되면 버튼 없이 '막힘'으로 보인다. `depends_on`이 있는 결정은 앞선 결정에 답하기 전까지 비활성으로 그려진다.
  - 답하기는 실제로 실행을 띄운다: 이슈 감시 실행은 `issue-auto.sh answer`를 거치며 `BOARD_ISSUE_AUTO_SH`로 경로를 바꿀 수 있다(인자를 기록하는 가짜 스크립트, `tests/board-issue.sh`와 같은 방식). 일반 이슈 실행은 `<repo>/.ai-harness/workflows/workflow-driver.sh resume`을 띄우므로 fixture 저장소에 가짜 driver를 둔다. 실제 실행에는 답하지 않는다.
  - 토스트: localStorage `hb-ia-seen`은 마지막으로 본 `runs.jsonl` 줄 번호다. 첫 로드는 기준선만 정하므로 토스트를 보려면 로드 전에 init script로 더 낮은 값(예: `1`)을 넣는다. 폴링은 하네스 동작 탭·설정에서 15초, 그 밖에서 60초다.
  - 설정 묶음은 격리 데이터 디렉터리의 `config`를 `issue-auto.sh configure`와 `HM_ISSUE_AUTO_MERGE`로 쓴다. 사용자 `~/.ai-harness/config`는 건드리지 않는다.

## 렌더 대상

화면은 위 표의 렌더 대상(사용자가 실제로 보는 엔진)으로 렌더링한다. 도구는 Playwright다. 저장소에 의존성이 없고, `scripts/landing-browser.mjs`의 `launchBrowser({ engine })`(`chromium`·`webkit`·`firefox`, 기본 `chromium`)가 npx 캐시(`~/.npm/_npx/*/node_modules/playwright`) 또는 `LANDING_PLAYWRIGHT`에서 찾아 그 엔진만 띄운다. 증거에는 실제로 쓴 엔진을 남긴다.

- Playwright나 선언한 엔진이 없으면 설치는 사용자 승인 뒤에만 한다(예: `npx playwright install webkit`).
- 선언한 엔진을 쓸 수 없으면 다른 엔진으로 대신 렌더링하지 않는다. 그 화면은 unverified로 남기고 이유를 적는다.

## 뷰포트·테마

- 뷰포트: 최소 360px(`--size-viewport-min`), 중단점 760px(`--breakpoint-narrow`)·1024px(`--breakpoint-wide`). 검토는 360·760 근처·1280 세 폭을 본다.
- 테마: light·dark. OS 설정(`prefers-color-scheme`)을 따르고 `<html data-theme>`가 이긴다.

## 기계 검사

글자로 확인할 수 있는 디자인 규칙은 스크립트가 본다. 화면을 고친 뒤 전부 통과해야 한다.

```bash
bash scripts/design-system.sh check      # 화면에 실은 토큰·부품 사본이 원본과 같은지
bash scripts/design-system.sh contrast   # 규칙 문서가 허용한 전경/배경 쌍의 대비(라이트·다크)
bash scripts/design-system.sh lint       # 중단점 폭·disabled 커서와 흐림·강조 면 글자색·danger 알림 문구
```

토큰·부품 원본(`docs/design-system/tokens.css`·`components.css`)을 고쳤으면 `bash scripts/design-system.sh sync`로 세 화면의 사본을 맞춘 뒤 검사한다.

## 디자인 점검

- 디자인 규칙 문서: `docs/design-system.md` (상태 `draft` — `## 메타`)
- 축 대응: 규칙 문서가 `design-audit` 필수 절 이름을 그대로 쓴다 — A `## 레이아웃`, B `## 색과 상태`, C `## 컴포넌트`, D `## 형제 목록`, E `## 문구`
- 화면 분류와 형제: 규칙 문서 `## 레이아웃`의 분류 표(목록·요약·설정·상세)와 `## 형제 목록`
- 기준 화면: `docs/design-system/reference.html`
- 값의 근거 파일: `docs/design-system/tokens.css`(토큰), `docs/design-system/components.css`(공용 부품), `docs/design-system/contrast-pairs.tsv`(대비 쌍)
- 공용 부품을 함께 쓰는 화면: 보드·리포트·기준 화면은 같은 `tokens.css`(리포트는 토큰만)와 `components.css` 사본을 싣는다. 공용 부품이나 토큰을 바꾸면 세 화면을 모두 다시 본다
- 디자인 시스템 스캐폴드 도구: `/ai-harness:design-system-builder`
