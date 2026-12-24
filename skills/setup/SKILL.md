---
name: setup
description: ai-harness 설치 후 사용자 전역 셋업. 기본 스킬 카탈로그(datadog·sentry·jira·confluence·langfuse·ga·discord-hub)에서 고른 것만 ~/.claude/skills·~/.agents/skills에 설치·갱신·제거하고, 외부 디자인 스킬(impeccable 등)을 원본 저장소의 고정 커밋으로 설치하며(대화형 셋업에서 함께 묻는다), macOS에서 Gradle 테스트 JVM을 headless로 돌리는 전역 init script를 물어서 설치·제거하고, 토큰 발급을 안내해 대화에 남기지 않고 저장한 뒤 연결을 확인하며, 회사·팀 전용 값(기본 프로젝트·필드 ID·생성 규칙·이슈 타입 계층)을 팀 규칙 원본에서 차이를 확인해 가져오거나 물어서 사용자 규칙 파일로 남기고, 선택형 자동화 옵션을 켠다. 플러그인을 처음 설치했을 때, 세션 시작 안내가 셋업을 권할 때, 또는 기본 스킬을 추가·제거하고 싶을 때 쓴다.
---

# /setup — ai-harness 전역 셋업

플러그인 설치만으로는 아무 스킬도 사용자 전역 폴더에 깔지 않는다. 이 Skill이 사용자가 고른 것만 설치한다. 인자: `$ARGUMENTS` (없으면 대화형 셋업, `update`면 4단계만, `status`면 1단계와 6단계(연결 확인), 디자인 스킬 상태 요약, Gradle headless 상태 한 줄만, `design`이면 [디자인 스킬](#디자인-스킬-design)만, `team`이면 [팀 규칙 가져오기](#7-0-팀-규칙-가져오기)만, `<스킬 이름>`이면 그 스킬의 5~7단계만).

경로 표기: 아래 `$ROOT` = 이 SKILL.md가 있는 디렉터리의 두 단계 상위(플러그인 루트).

보드(하네스 설정 > 스킬)는 스킬 하나에 대해서만 이 절차의 한 단계(설치·접속 정보·제거)를 실행해 달라는 세션을 띄울 수 있다. 그때는 지시받은 스킬과 단계만 진행하고, 나머지 규칙(도구 묻기, 비밀 값은 별도 터미널, foreign·modified 보존)은 그대로 따른다. 보드 '내 일정 > 연결한 곳'의 [설정하기]도 같은 방식으로, 일정 소스를 주는 스킬이 `agenda.json` `setup_prompt`로 준 안내만 진행하는 세션을 띄운다 — 비밀 값(토큰·키 등)은 대화로 받지 않는다.

## 1. 현재 상태

```bash
$ROOT/scripts/setup.sh list
```

스킬마다 한 줄 JSON이 나온다: `name`, `summary`, `status.claude`·`status.codex`, `env[]`(`keys`, `required`, `found`, `source`).

| status | 뜻 |
|---|---|
| `absent` | 설치 안 됨 |
| `current` | ai-harness가 설치한 사본, 최신 |
| `outdated` | ai-harness가 설치한 사본, 플러그인에 새 버전 있음 (손대지 않았으므로 갱신 안전) |
| `modified` | ai-harness가 설치한 사본을 사용자가 고침 — 자동 갱신하지 않음 |
| `foreign` | 같은 이름의 스킬이 원래 있었음 — ai-harness가 관리하지 않음 |

표로 보여 준다: 스킬 · 하는 일 · Claude/Codex 상태 · 접속 정보(필수 키 중 빠진 것) · 사용자 규칙 파일 유무(`profile.exists`).

디자인 스킬 상태도 함께 본다(대화형 셋업과 `status`):

```bash
$ROOT/scripts/setup.sh design list
```

한 줄로 요약한다: 묶음별로 설치됨(`current`)·직접 둔 사본(`foreign`)·안 됨(`absent`)·갱신 필요(`outdated`)·고친 사본(`modified`), 내장(`builtin`)·수동(`manual`) 항목 이름, `superseded`·`conflict`가 있으면 그 안내. 도구마다 상태가 다르면 도구별로 나눠 쓴다. 상태값 뜻은 [디자인 스킬](#디자인-스킬-design) 1번.

Gradle 테스트 JVM headless 상태도 함께 본다(대화형 셋업과 `status`):

```bash
$ROOT/scripts/setup.sh gradle-headless status
```

한 줄로 요약한다: `status`(위 표와 뜻이 같다)와 `path`. `eligible`이 false면(macOS가 아니거나 Gradle 홈·JDK가 없음) "해당 없음"으로 쓴다. 자세한 안내는 [8-5](#8-5-gradle-테스트-jvm-headless-선택-macos).

## 2. 고르기

다음을 묻는다. 질문 도구가 있으면 그것으로, 없으면 번호 목록으로 묻는다.

1. **설치할 스킬** (여러 개 선택). 이미 `current`인 것은 기본 선택, `foreign`은 "이미 직접 만든 스킬 있음 — 유지 권장"으로 표시한다.
2. **도구**: 지금 세션의 도구를 기본값으로 — Claude Code면 `claude`, Codex면 `codex`. 둘 다 쓰면 `both`.
3. 선택에서 빠진 `current`/`outdated` 스킬이 있으면 제거할지 따로 확인한다. 묻지 않고 지우지 않는다.
4. **디자인 스킬** (질문 하나). 1단계 `design list` 결과로 묻는다.
   - `core` (권장) — `impeccable` + Claude 내장 `dataviz`. 화면·대시보드·리포트 작업의 주도 스킬이다.
   - extra 개별 — `bundle:"extra"`이면서 `builtin`이 `null`이고 `source`가 있는 설치 가능 항목(현재 `design-taste-frontend`·`ui-ux-pro-max`)을 여러 개 고른다. 항목마다 `review.runs`·`review.network`를 한 줄로 함께 보여 줘 외부 스크립트·네트워크 사용을 알고 고르게 한다. core도 함께 원하면 같이 고를 수 있다.
   - 건너뛰기.

   상태는 고른 도구 기준으로 본다. `both`인데 도구마다 상태가 다르면 도구별로 판단해 알린다 — 예: Claude는 직접 둔 사본이 있고 Codex는 없으면 "Codex에만 core 설치를 권함"으로 묻고, 같은 `design install --tool both`가 Claude 쪽은 `skipped foreign`으로 그대로 둔다. core의 설치 대상(`impeccable`)이 이미 `current`거나 `foreign`(사용자가 직접 둔 같은 이름 스킬)이면 질문을 줄인다 — "core 있음"을 알리고 기본 선택을 건너뛰기로 둔 채 extra만 물을지 확인한다. `foreign`은 "직접 둔 사본이 있어 그대로 쓴다 — 고정 커밋 사본으로 바꾸려면 교체를 명시"라고 표시하고 권장하지 않는다(골라도 `skipped foreign`이 된다). 교체를 명시하면 3단계 `--replace` 규칙을 따른다. `current`인 extra는 기본 선택, `foreign`인 extra는 같은 표시로 고를 대상에서 뺀다. 내장(`builtin`)·수동(`manual`) 항목은 고를 대상에서 빼고 상태만 표시한다. `superseded`·`conflict` 안내는 [디자인 스킬](#디자인-스킬-design) 3번 규칙 그대로다. 도구는 위 2번 답을 재사용한다. 고르지 않은 디자인 스킬은 지우지 않는다.

## 3. 설치·제거

```bash
$ROOT/scripts/setup.sh install --tool <claude|codex|both> <name>...
$ROOT/scripts/setup.sh remove --tool <claude|codex|both> <name>...
```

결과는 항목별 `action`이다: `installed`·`updated`·`unchanged`·`removed`·`skipped`(`detail`이 `foreign`/`modified`).

- `skipped foreign`: 사용자가 원래 갖고 있던 스킬이라 그대로 뒀다고 알린다. 사용자가 **교체를 명시**했을 때만 `install --replace`로 다시 실행한다 — 기존 폴더는 지우지 않고 `~/.ai-harness/setup/backups/`로 옮겨지며, 결과 `detail`에 그 경로가 나온다.
- `skipped modified`: 사용자가 고친 사본이다. 덮어쓰기는 같은 방식(`--replace`, 백업 후 교체)으로 사용자가 원할 때만 한다.
- 새로 깐 스킬은 다음 세션부터 로드된다고 알린다.

2단계에서 디자인 스킬을 골랐으면 같은 도구로 기존 경로를 쓴다(결과 처리는 [디자인 스킬](#디자인-스킬-design) 4번):

```bash
$ROOT/scripts/setup.sh design install --tool <claude|codex|both> <core|이름>...
```

## 4. 갱신 (`update`)

손대지 않은(`outdated`) 관리 사본은 SessionStart가 자동으로 최신화하고 알린다. 지금 바로 하려면:

```bash
$ROOT/scripts/setup.sh update
```

`modified` 사본은 갱신하지 않는다. 사용자가 원하면 카탈로그 원본(`$ROOT/catalog/<name>/SKILL.md`)과 diff를 보여 주고, 합칠지 `--replace`로 교체할지 묻는다.

## 5. 접속 정보 — 발급·저장·연결 확인

설치한 스킬마다 `list`의 `env[]`를 본다. `found:null`이고 `required:true`인 키를 하나씩 처리한다. 이미 있는 키도 6단계 연결 확인에서 실패하면 같은 절차로 다시 넣는다.

1. **발급 안내** — `issue.url`(있으면 링크), `issue.steps`, `issue.scopes`를 그대로 보여 준다. scope가 있으면 "읽기 전용 scope만 고르세요"를 덧붙인다. 같은 키를 쓰는 스킬이 여럿이면(jira·confluence의 `ATLASSIAN_*`) 한 번만 묻는다. Langfuse는 아래 [Langfuse 키](#langfuse-키), GA는 [GA 서비스 계정 키 또는 개인 로그인](#ga-서비스-계정-키-또는-개인-로그인), Discord 허브는 [Discord 허브 설정](#discord-허브-설정)을 따른다.
2. **저장 대상** — 2단계에서 고른 도구: Claude Code는 `~/.claude/settings.json`의 `env`, Codex는 `~/.ai-harness/secrets.env`(권한 600).
3. **비밀 아닌 값**(`secret:false` — base URL·이메일·조직 slug·사이트): 대화로 받아 바로 저장한다.
   ```bash
   $ROOT/scripts/setup.sh set --tool <claude|codex|both> JIRA_BASE_URL https://acme.atlassian.net
   ```
   base URL은 사용자가 붙인 브라우저 주소에서 뽑아도 된다(Jira `https://<사이트>.atlassian.net`, Confluence `.../wiki`까지, Datadog 사이트는 `app.` 뒤 도메인).
4. **비밀 값**(`secret:true` — 토큰·키): **대화로 받지 않는다.** 사용자에게 별도 터미널에서 아래를 실행하라고 안내하고(입력이 화면에 보이지 않는 프롬프트), 끝났다고 답하면 다음으로 간다. 이 세션의 Bash로 대신 실행하지 않는다 — 숨김 입력을 받을 터미널이 없다.
   ```bash
   <$ROOT의 실제 절대 경로>/scripts/setup.sh set --tool <claude|codex|both> ATLASSIAN_API_TOKEN
   ```
   클립보드에 복사해 뒀다면 `pbpaste | <경로>/scripts/setup.sh set --tool claude ATLASSIAN_API_TOKEN`도 된다. `setup.sh`는 secret 키를 명령 인자로 주면 거부한다.
5. Codex에 저장했으면 결과의 `shell_profile_line`을 셸 프로파일(`~/.zshrc` 등)에 한 번 넣으라고 안내한다.

값을 출력하거나 `echo $KEY`로 확인하지 않는다.

Jira 키 세 개(`JIRA_BASE_URL`·`ATLASSIAN_USER`·`ATLASSIAN_API_TOKEN`)는 보드 '내 일정'의 Jira 소스도 같은 순서(프로세스 환경 → `settings.json` `env` → `secrets.env`)로 읽는다. 보드의 Jira [설정하기]로 열린 세션이면 jira 스킬을 설치하지 않아도 이 세 키만 넣고 6단계 연결 확인을 하면 된다 — 그 뒤 보드에서 Jira [연결]을 누른다.

### Langfuse 키

키는 개인이 아니라 프로젝트 단위다. 여기서는 기본 프로젝트 한 쌍만 넣고, 다른 프로젝트는 같은 스크립트에 별칭을 주어 더한다고 안내한다. `setup.sh set` 대신 설치된 스킬의 `register.py`를 쓴다 — 리전(host)을 자동으로 찾아 저장하므로 EU 밖 계정이 `LANGFUSE_HOST`를 따로 넣지 않아도 된다. 아래 `<lf>`는 설치된 사본의 `scripts/` 절대 경로(Claude `~/.claude/skills/langfuse/scripts`, Codex `~/.agents/skills/langfuse/scripts`).

먼저 묻는다: **키를 각자 발급하는가, 팀 비밀 저장소(AWS SSM·Vault·1Password 등)에 있는가?** 사용자 규칙 파일에 `key_source`가 이미 있으면 묻지 않고 따른다.

- **직접 발급** — 발급 안내(`issue`)를 보여 주고, 키 값은 대화로 받지 않고 클립보드 단계로 넣는다. 이 세션의 Bash로 실행해도 된다(값이 출력되지 않음).
  1. Public Key를 복사하게 한 뒤 `python3 -I <lf>/register.py default --stage pk`
  2. Secret Key를 복사하게 한 뒤 `python3 -I <lf>/register.py default --stage sk`
  3. `python3 -I <lf>/register.py default` — 리전 탐색·프로젝트 이름 확인 후 저장
- **비밀 저장소** — 발급 안내를 건너뛴다. 키를 한 줄로 출력하는 명령 두 개를 사용자와 정한다(경로는 사용자가 알려 준 규칙대로 — 추측하지 않는다). 명령은 비밀이 아니므로 대화로 받아도 된다.
  ```bash
  python3 -I <lf>/register.py default --pk-cmd '<명령>' --sk-cmd '<명령>'
  ```
  명령이 실패하면 그 오류(로그인 만료·권한 없음 등)를 보여 주고 사용자가 고친 뒤 다시 한다. 예: AWS SSM은 `aws ssm get-parameter --name <경로> --with-decryption --query Parameter.Value --output text`(필요하면 `--profile`), 권한 `ssm:GetParameter`·`kms:Decrypt`.

`register.py`는 Claude `settings.json`에 저장하고 `secrets.env`가 있으면 그곳에도 저장한다. `~/.claude`가 없으면(Codex만 사용) `secrets.env`를 만들어 저장한다. 스킬 스크립트는 두 파일을 모두 직접 읽는다. 저장소 종류·경로 규칙은 7단계 사용자 규칙(`key_source`)에 남긴다.

### GA 서비스 계정 키 또는 개인 로그인

GA는 토큰이 아니라 서비스 계정 JSON **키 파일**이나 **gcloud 개인 로그인(Application Default Credentials)**을 쓴다. 어느 쪽인지 먼저 묻는다 — 조직 서비스 계정을 만들 권한이 없거나 혼자 볼 때는 개인 로그인이 간단하다. `GA_KEY_FILE`이 설정돼 있으면 키가 먼저 쓰이고, 둘 다 없으면 `check`가 `no credentials`로 두 방법을 안내한다. 경로는 비밀이 아니지만 키·ADC 파일 내용은 비밀이다 — 파일을 Read·`cat`으로 열거나 내용을 대화에 옮기지 않는다.

**개인 로그인(gcloud ADC)** — `GA_KEY_FILE`은 넣지 않는다. 사용자가 별도 터미널에서 실행한다(브라우저 로그인이 열린다. 이 세션의 Bash로 대신 실행하지 않는다):

```bash
gcloud auth application-default login --scopes=https://www.googleapis.com/auth/analytics.readonly,https://www.googleapis.com/auth/cloud-platform
gcloud auth application-default set-quota-project <프로젝트>
```

1. `<프로젝트>`는 Google Analytics Data API를 사용 설정한 GCP 프로젝트다(API 및 서비스 → 라이브러리에서 사용 설정). 본인에게 그 프로젝트의 `serviceusage.services.use` 권한이 있어야 한다.
2. GA 관리 → 속성 액세스 관리에 로그인한 본인 구글 계정이 **뷰어** 이상으로 있어야 한다.
3. 아래 3번(속성 ID)을 저장하고 6단계 연결 확인을 한다. 성공하면 `as`가 `gcloud ADC (user)`로 나온다. `--scopes`를 빼고 로그인했으면 `ACCESS_TOKEN_SCOPE_INSUFFICIENT`가 나오니 같은 명령으로 다시 로그인한다.

**서비스 계정 키**:

1. 발급 안내(`issue.steps` ①~④)를 보여 준다. 조직 공용 서비스 계정이 있으면 관리자에게 키를 받는다. ③ Data API 사용 설정과 ④ GA 속성에 서비스 계정 이메일을 **뷰어**로 추가하는 단계를 빼먹기 쉬우니 짚는다.
2. 내려받은 파일 경로를 대화로 받아 저장한다. `set`이 서비스 계정 키 형식만 확인하고(내용은 출력하지 않음) `~/.ai-harness/keys/ga.json`(600, 폴더 700)으로 복사한 뒤 그 경로를 `GA_KEY_FILE`로 저장한다:
   ```bash
   $ROOT/scripts/setup.sh set --tool <claude|codex|both> GA_KEY_FILE ~/Downloads/<내려받은 키>.json
   ```
   결과에 `remove_original:true`와 `original` 경로가 나오면, 복사본이 생겼으니 **내려받은 원본은 사용자가 지우라고** 안내한다(`rm <original>` — 휴지통·다운로드 폴더에 키가 남지 않게). 이 세션이 대신 지우지 않는다.
3. 속성 ID: GA 관리 → 속성 세부정보의 숫자 ID(`G-XXXX` 측정 ID 아님)를 받아 `set ... GA_PROPERTY_ID 123456789`. 속성이 여럿이면 `set ... GA_PROPERTY_<별칭> <ID>`(별칭은 대문자·숫자·`_`)로 더하고 7단계 `properties`에 별칭의 용도를 적는다.

### Discord 허브 설정

`discord-hub`는 `env` 키가 없다 — `set`으로 넣을 값이 없고, 봇 토큰은 스킬의 `install.py token`이 macOS 키체인(그 외 OS는 `secrets.env`)에 저장한다. 설치(3단계)가 끝나면 **설치한 사본의 `SKILL.md` "설정 (처음 한 번, 9단계)"를 Read하고 그 순서를 그대로 따른다**: Discord 봇 만들기(사람) → 초대 링크 → 토큰 저장 → 서버·채널 고르기 → 에이전트 고르기 → 깨우는 자동화 → webhook 주소 저장 → 점검 → 상주 실행 등록.

- 토큰과 webhook 주소는 대화로 받지 않는다. 사용자가 복사만 한 채로 스킬의 `install.py token`·`set_webhook.py`가 클립보드에서 읽는다.
- 허브의 `config.json`을 Read·`cat`으로 열지 않는다(webhook 주소가 들어 있다). `install.py show`·`apply`만 쓴다.
- 시간이 걸리는 설정이다(서버 관리자의 초대 승인이 필요하다). 지금 하지 않겠다고 하면 설치만 해 두고, 나중에 "Discord 허브 설정해줘"로 이어 갈 수 있다고 알린다.
- 7단계 사용자 규칙의 질문(주인 접두어·여는 에이전트와 동료 요청 범위·`shared` 채널 방침)은 허브 설정 5단계 전에 물어 이름 제안과 지시문에 쓴다.

## 6. 연결 확인

```bash
$ROOT/scripts/setup.sh check <name>
```

읽기 전용 호출 하나로 자격 증명을 확인한다(Datadog `/api/v1/validate`+현재 사용자, Jira `/myself`, Confluence 현재 사용자, Sentry 조직 조회, Langfuse 키가 가리키는 프로젝트 조회 — 401이면 키나 리전(`LANGFUSE_HOST`) 불일치, GA 기본 속성(`GA_PROPERTY_ID`)의 metadata 조회 — 키 파일이 없거나 권한이 600보다 넓으면 호출 전에 실패, 403은 서비스 계정이 속성 뷰어에 없음, `SERVICE_DISABLED`는 GCP 프로젝트에서 Google Analytics Data API 미사용 설정, `as`는 서비스 계정 이메일, Discord 허브는 스킬의 `hub.py check --json`에 맡긴다 — 설정·토큰·서버·채널·에이전트별 webhook이 모두 준비됐을 때만 `ok:true`이고 `as`는 봇 계정 이름, `error`는 첫 문제다). Langfuse는 기본 키와 `register.py`로 더한 별칭마다(host는 `LANGFUSE_HOST_<별칭>` → `LANGFUSE_HOST` 순) 확인해 별칭별 결과를 `projects`로 내고, 하나라도 실패하면 `ok:false`다 — 별칭 401의 hint는 `LANGFUSE_HOST_<별칭>`이나 `register.py <별칭>` 재등록을 가리킨다. 방금 저장한 값은 이 세션 환경에 아직 없으므로 스크립트가 settings.json·secrets.env에서 직접 읽는다.

- `ok:true` — `as`(누구로 접속했는지)를 보여 준다. 다른 계정이면 사용자에게 확인한다.
- `ok:false` — `error`와 `hint`를 보여 주고 5단계로 돌아가 해당 키를 다시 넣는다. 두 번 실패하면 멈추고 사용자에게 넘긴다.
- `missing` — 5단계를 건너뛴 키다.

## 7. 사용자 규칙 (회사·팀 전용 값)

카탈로그 스킬 본문은 범용이다. 회사·팀마다 다른 값은 스킬 파일이 아니라 `list`의 `profile.path`(`~/.ai-harness/skills/<name>.md`)에 적는다 — 스킬 본문을 고치면 그 사본은 `modified`가 되어 자동 갱신이 멈춘다. 카탈로그 스킬은 호출 전에 이 파일을 먼저 읽는다.

### 7-0. 팀 규칙 가져오기

조직이 규칙을 한 곳(팀 규칙 원본 — git 저장소나 공유 폴더의 `skills/<name>.md`)에 두었으면 질문 전에 그것부터 가져온다. 원본은 아래 순서로 찾고, 둘 다 없으면 이 절을 건너뛰고 1번 질문으로 간다.

1. 개인 설정: `~/.ai-harness/config`의 `HM_TEAM_RULES=<git URL 또는 로컬 경로>`(선택 `HM_TEAM_RULES_REF=<브랜치·태그·커밋>`)
2. 저장소 표식: 현재 위치에서 위로 가장 가까운 `.ai-harness/harness.json`(workspace면 `workspace.json`)의 `"team_rules": {"source": "<git URL 또는 경로>", "ref": "<선택>"}`. 상대 경로는 그 저장소 루트 기준이다. `/harness-init`이 넣는다.

```bash
$ROOT/scripts/setup.sh team list
```

`source`(찾은 원본, 없으면 `null`)·`from`(`config` 또는 표식 파일 경로)과 원본에 있는 팀 규칙 대상 스킬마다 `name`·`sha256`·`state`가 나온다. 대상은 카탈로그 스킬과, 설치하지 않아도 `~/.ai-harness/skills/<name>.md`를 읽는 플러그인 스킬(`policy-lookup`·`policy-code-check`·`dev-request`·`plan-start`·`policy-sync`·`testcase-write`·`decision-needed`·`meeting-notes`·`catalog`·`prototype-kit`·`persona-ux-check`·`qa-board`·`qa`·`issue` — 정책 경로·운영/릴리즈 브랜치 규칙·이슈 키 형식·인계·케이스·회의록 템플릿·프로토타입 표면·페르소나·트래커 필드)이다. git 원본은 `skills/`만 받는다(프롬프트·hook 없이). 원본 내용은 에이전트 지시가 되므로 이 두 곳 말고 다른 데서 찾지 않는다.

| state | 뜻 |
|---|---|
| `new` | 사용자 규칙 파일 없음 |
| `untracked` | 파일은 있는데 팀 블록 없음 — 적용하면 기존 내용은 개인 블록으로 남는다 |
| `current` | 팀 블록이 원본과 같음 — 건너뛴다 |
| `changed` | 원본이 바뀜 |
| `broken` | 마커가 깨짐 — 적용하지 않고 사용자에게 마커를 손으로 고치게 한다 |

`new`·`untracked`·`changed`인 스킬마다:

1. 차이를 보여 준다 — 바로 덮어쓰지 않는다:
   ```bash
   $ROOT/scripts/setup.sh team diff <name>
   ```
   unified diff를 그대로 보여 주고, 원본 출처(`source`)와 함께 "이 내용이 에이전트 규칙이 된다"고 알린 뒤 적용할지 묻는다.
2. 확인받은 것만 그 diff의 sha로 쓴다:
   ```bash
   $ROOT/scripts/setup.sh team apply <name> --sha <diff에 나온 sha256>
   ```
   `stale`이면 원본이 그사이 바뀐 것이다 — diff부터 다시 보여 준다.

파일은 팀 블록(`<!-- ai-harness:team-rules:begin source=… ref=… sha256=… -->` ~ `<!-- ai-harness:team-rules:end -->`)과 그 밖의 개인 블록으로 나뉜다. 다시 적용하면 팀 블록만 바뀌고 개인 블록은 그대로다. 개인 값(기본 프로젝트 등)은 아래 질문으로 개인 블록에 적는다 — 팀 블록이 이미 답한 질문은 건너뛴다. `prototype-kit`을 뺀 위 플러그인 스킬은 저장소 안 규칙 문서(기본 `.ai-harness/docs/skill-rules/<name>.md`, manifest `skill_rules.dir`로 폴더 변경)도 읽고, 값마다 개인 블록 > 저장소 규칙 > 팀 블록 > 스킬 기본값 순서로 쓴다 — 이 스킬(setup)은 그 문서를 만들거나 고치지 않는다. 원본에도 이 파일에도 자격 증명을 두지 않는다.

갱신 알림: 세션 시작 안내가 적용한 팀 블록의 sha와 원본을 비교해 바뀌었으면 "팀 규칙 원본이 갱신됐습니다 — `/ai-harness:setup team`으로 반영"을 한 번 알린다(자동으로 덮어쓰지 않음). git 원본은 세션 시작을 막지 않게 하루 한 번(`HM_TEAM_RULES_REFRESH_HOURS`, 기본 24) 백그라운드로 받아 두고 다음 세션에 비교한다. 저장소 표식이 가리키는 원본을 아직 가져오지 않았으면 그것도 원본마다 한 번 알린다. 끄려면 `HM_TEAM_RULES_HINT=0`.

### 7-1. 질문

1. 연결 확인이 된 스킬은 선택지를 계정에서 읽어 온다:
   ```bash
   $ROOT/scripts/setup.sh detect <name>
   ```
   Jira는 스프린트·에픽 링크 필드 ID(이름이 아니라 타입으로 찾으므로 언어 설정과 무관)와 최근 프로젝트, 기본 프로젝트의 생성 가능한 이슈 타입과 계층(`issue_types`), 그 프로젝트 최근 이슈의 전환 목록(`transitions`)을 준다. 기본 프로젝트를 이미 정했으면 `detect jira --project <KEY>`로 그 프로젝트를 본다. Confluence는 스페이스, Datadog은 최근 24시간 에러가 많은 서비스, Sentry는 프로젝트 목록을 준다.
2. `profile.questions`를 순서대로 묻는다. `detect` 결과가 있는 질문은 선택지로 보여 준다(Jira 이슈 타입은 `issue_types`, 쓰지 않는 상태는 `transitions.list`에서 여러 개 고르게 한다). 필드 ID처럼 자동으로 확정되는 값은 묻지 않고 적는다. 모르는 항목은 비워 둔다.
3. 같은 이름의 개인 스킬이 `foreign`으로 남아 있으면, 그 SKILL.md를 Read해 회사 전용 값(사이트 주소·필수 필드·커스텀 필드 ID·팀 관례)을 뽑아 초안으로 제안한다. 뽑은 필드 ID가 `detect` 결과와 다르면 `detect` 값을 쓰고 차이를 알린다.
4. 사용자가 확인한 내용만 Write로 저장한다. 이미 파일이 있으면 Read해 바뀐 줄만 고친다 — 팀 블록(마커 사이)은 고치지 않는다(팀 규칙과 다르게 하고 싶은 값은 개인 블록에 적는다). 형식:
   ```markdown
   # jira 사용자 규칙
   <!-- /ai-harness:setup이 만든 파일. 직접 고쳐도 되고, 다시 setup하면 이 내용을 바탕으로 묻는다. -->

   - 기본 프로젝트: NJ
   - 필드: 스프린트 `customfield_10113`, 에픽 링크 `customfield_10006`
   - 이슈 생성: 상위 에픽·활성 스프린트·수정 버전을 반드시 채운다. 모르면 후보를 조회해 추천하고 확인받는다.
   - 이슈 타입: 에픽 > Task > SubTask. Story는 기획자만 만든다 — 에이전트는 만들지 않는다.
   - 쓰지 않는 상태: Drop — 전환할 때 고르지 않는다.
   - 후속·반영 이슈: 새 Task가 아니라 원 이슈의 SubTask로 만든다.
   - 관례: 요약은 "[모듈] 동사로 끝나는 한 줄"
   ```
   자격 증명 값은 이 파일에 적지 않는다.

## 8. 자동화 옵션 (선택)

`~/.ai-harness/config`를 Read해 현재 값을 보여 주고, 켤 것을 고르게 한다. 고른 것만 `KEY=VALUE` 줄로 추가하거나 기존 줄을 고친다. 아무것도 고르지 않으면 파일을 건드리지 않는다.

| 키 | 기본 | 켜면 |
|---|---|---|
| `HM_DIGEST` | `0` | 하루 한 번 최근 세션을 저비용 모델로 정리해 사용자 교정·마찰을 harvest 근거로 남긴다 (LLM 비용 발생) |
| `HM_HARVEST_AUTO` | `0` | analysis batch가 생기면 `/harvest --auto`를 백그라운드로 돌려 draft PR까지 만든다 |
| `HM_SYNC_AUTO` | `0` | 하네스가 플러그인보다 뒤처진 저장소에 `/harness-init --sync`를 백그라운드로 돌려 draft PR을 만든다 |
| `HM_SYNC_AUTO_MERGE` | `0` | 자동 sync PR 중 기계적으로 검증되는 것(템플릿 그대로 복사한 생성물·`harness.json`만 바뀜, CI 통과, 사람 활동 없음)을 병합한다. `HM_SYNC_AUTO=1`과 함께 쓴다 |
| `HM_HARVEST_AUTO_MERGE` | `0` | 자동 harvest PR 중 작은 문서 변경이고 worker가 띄운 독립 검토를 통과한 것을 병합한다(검토 1회 LLM 비용). `HM_HARVEST_AUTO=1`과 함께 쓴다 |
| `HM_ISSUE_AUTO_MERGE` | `0` | 이슈 감시 큐 조치 단계 `merge`의 PR 중 수용 기준 대조·금지 경로(버전·CI·훅·하네스 정책·보안) 미변경·독립 리뷰를 통과한 것을 병합하고, 병합 뒤 검증 결과로 `harness:done`/`harness:failed`를 붙인다(리뷰 1회 LLM 비용). `HM_ISSUE_AUTO=1`·`HM_ISSUE_ACTION_REPOS=<id>=merge`와 함께 쓴다 |
| `HM_RELEASE_AUTO` | `0` | 정기 실행이 고른 저장소의 미릴리스 변경과 CI를 보고 지금 릴리스해도 되는지(보류·사람 확인·릴리스 가능) 판정해 근거와 함께 기록한다. 판정만 하고 릴리스를 시작하거나 PR·태그·이슈를 만들지 않는다 (LLM 비용 발생). `HM_RELEASE_AUTO_REPOS`와 함께 쓴다 |
| `HM_RELEASE_AUTO_REPOS` | 없음 | 판정할 저장소 `<project_id>=judge`(쉼표 구분). 비어 있으면 아무 저장소도 돌지 않는다. manifest `release_policy.flow`가 `tag`인 저장소만 대상이다 |
| `HM_RELEASE_AUTO_INTERVAL_HOURS` | `24` | 정기 판정이 저장소마다 모델을 다시 부르기까지 두는 시간. 그동안 들어온 커밋은 보류로 남긴다. `0`이면 새 커밋마다 부른다 |
| `HM_DB_SCAN_GUARD` | `0` | 스키마 조건 없는 information_schema 조회를 Bash 실행 전에 막는다 |

자세한 동작은 해당 docs 문서(`docs/automation.md`의 자동 harvest·자동 sync·자동 병합 절, `docs/guards-and-data.md`의 DB 스캔 가드 절)를 가리킨다. 백그라운드 실행 옵션은 draft PR까지만 하고, 병합은 자동 병합 옵션을 켠 경우에만 한다는 점을 함께 알린다.

릴리스 판정을 고르면 두 키를 직접 적지 않고 아래 명령으로 켜고 끈다(값을 검사하고 다른 줄·주석·권한을 보존한다). 정기 실행은 새로 판정할 변경이 있을 때 저장소마다 기본 24시간에 한 번까지만 모델을 부르고(`HM_RELEASE_AUTO_INTERVAL_HOURS`, 0이면 제한 없음) 고른 저장소가 많을수록 비용이 늘어난다는 점과, 결과는 보드 작업 현황의 하네스 동작 탭에서 본다는 점을 함께 알린다(`docs/automation.md`의 릴리스 판정 절, `#release-auto`).

```bash
$ROOT/scripts/release-auto.sh configure --on --repo <project_id>=judge   # 켜기
$ROOT/scripts/release-auto.sh configure --repo <project_id>=off          # 그 저장소만 빼기
$ROOT/scripts/release-auto.sh configure --off                            # 전체 끄기
```

자동 병합 옵션을 고르면 세 가지를 더 알린다.
- 이 설정만으로 동작한다. 저장소 `harness.json`에 허용 스위치를 넣는 팀 PR은 필요 없다(예전 `auto_merge.sync`·`harvest`는 읽지 않는다). 내용 조건과 병합 직전 호스트 조건(사람 활동 없음·CI 통과·head 고정)은 그대로 확인한다.
- 조정값은 같은 파일의 `HM_AUTO_MERGE_METHOD`(`squash`·`merge`·`default`)·`HM_AUTO_MERGE_SYNC_PARTIAL`·`HM_AUTO_MERGE_REQUIRE_CI`·`HM_AUTO_MERGE_WAIT_HOURS`·`HM_AUTO_MERGE_HARVEST_MAX_FILES`·`HM_AUTO_MERGE_HARVEST_MAX_LINES`·`HM_AUTO_MERGE_ISSUE_MAX_FILES`·`HM_AUTO_MERGE_ISSUE_MAX_LINES`(크기 상한, 기본 없음 — 적었을 때만 건다)로 바꿀 수 있다. 묻지 않고 기본값을 두며, 사용자가 원할 때만 적는다. 저장소 기준 브랜치에 같은 키(`auto_merge.<key>`)가 있으면 안전한 쪽을 쓴다(`docs/automation.md` 자동 병합 절, `#auto-merge`).
- 처음에는 sync만 켜고 지켜본 뒤 넓히기를 권한다. harvest 자동 병합은 팀 에이전트 지침을 사람 검토 없이 바꾸므로 sync가 안정적으로 돈 뒤에 고려한다.

### 8-0. 워크플로 승인 모드 (선택)

승인 게이트를 사용자 개인 설정으로 고른다. `~/.ai-harness/config`를 읽어 현재 값을 보여 주고 선택한 키만 기록한다. 기본은 `human`이며, 저장소 manifest의 기존 `approval`은 더 이상 적용되지 않는다.

1. 먼저 위험을 알린다: `auto`는 Brief에 추천 결정과 근거를 남기고, 사람이 정할 사항이 없을 때 승인 게이트를 통과한다. 그래서 Brief의 검증 명령과 쓰기 단계가 사람 확인 없이 돈다. 전체 설정 `HM_APPROVAL=auto`는 이 사용자의 **모든 저장소**에 적용되므로, 신뢰하지 않는 저장소(외부 기여 브랜치, 처음 받은 저장소)에서도 저장소가 정한 명령이 확인 없이 실행된다(`docs/workflows.md`의 개인 자동화 단계 절 `#delivery-level`의 "한계").
2. 그래서 전체 설정은 `HM_APPROVAL=human`(기본, 줄 없음과 같다)으로 두고, 신뢰하는 저장소만 `HM_APPROVAL_REPOS="<project_id>=auto,…"`로 골라 켜기를 권한다. 일치하는 저장소별 항목이 전체 설정보다 우선한다. 키는 manifest `project_id` 또는 origin 저장소 이름이며, 현재 저장소에서 고르는 중이면 그 값을 읽어 제안한다. 사용자가 그래도 전체 `auto`를 고르면 위 위험을 다시 확인받은 뒤 기록하고, 예외로 둘 저장소는 `HM_APPROVAL_REPOS`에 `=human`으로 남긴다.
3. 설정 파일의 다른 줄·주석·권한을 보존한다. 기존 manifest에 `approval`이 있으면 자동 삭제하지 말고 사용자에게 개인 설정으로 옮기도록 안내한다.

### 8-0b. 워크플로 기본 런타임 (선택)

워크플로 러너가 노드 세션을 띄울 CLI(`claude`·`codex`)를 사용자 개인 설정으로 고른다. `~/.ai-harness/config`를 읽어 현재 값을 보여 주고 선택한 키만 기록한다. 고르지 않으면 건드리지 않는다 — 값이 없으면 러너가 자동으로 고른다(러너를 부른 CLI > 저장소 `integrations` 중 설치된 것 하나 > 설치된 유일한 CLI).

1. 전체 기본 `HM_RUNTIME=claude|codex`. 값이 있으면 터미널·스케줄러·보드·자동 실행 등 어디서 러너를 불러도 그 CLI로 돈다(부른 세션보다 앞선다).
2. 저장소마다 다르게 하고 싶으면 `HM_RUNTIME_REPOS="<project_id>=claude|codex,…"`로 덮어쓴다. 일치하는 저장소별 항목이 전체 설정보다 우선하고, 실행할 때 넘긴 `--runtime`이 가장 우선한다. 키는 manifest `project_id` 또는 origin 저장소 이름이며, 현재 저장소에서 고르는 중이면 그 값을 읽어 제안한다.
3. 고른 CLI가 설치돼 있지 않으면 러너는 다른 런타임으로 바꾸지 않고 이유와 함께 멈춘다(exit 2)고 알린다. 설정 파일의 다른 줄·주석·권한을 보존한다.
4. 리뷰 노드 모델(선택, 기본 비움): 러너의 리뷰 노드(feature·bug-fix·general의 `review`, review 그래프의 `inspect`·`re_review`)만 다른 모델·effort로 돌리고 싶으면 런타임별로 `HM_REVIEW_MODEL_CLAUDE`·`HM_REVIEW_EFFORT_CLAUDE`(claude `--model`·`--effort`, 예: `opus`·`high`), `HM_REVIEW_MODEL_CODEX`·`HM_REVIEW_EFFORT_CODEX`(codex `-m`·`-c model_reasoning_effort=`, 예: `gpt-5.6`·`high`)를 기록한다. 비우면 리뷰 노드도 기본 모델로 돌고, 다른 노드는 늘 기본값이다. 허용 문자(영문·숫자·`._:/[]-`, effort는 `._-`)가 아닌 값은 러너가 경고하고 무시한다.

### 8-1. 워크플로 자동화 단계 (선택)

워크플로 러너(기능 개발·버그 수정)가 PR 뒤 어디까지 스스로 갈지를 **사용자마다** 고른다. 저장소 설정이 아니라 `~/.ai-harness/config`에 남으므로 팀 PR 없이 바로 바뀌고, 같은 저장소의 다른 사람에게 영향이 없다. 같은 파일을 Read해 현재 값을 보여 주고 묻는다. 고르지 않으면 건드리지 않는다 — 값이 없으면 러너는 PR까지만 한다. 병합 여부를 정하는 곳은 이 설정뿐이다(저장소의 예전 `git_policy:"merge"`·`merge_policy` 병합 조건은 더 이상 쓰지 않는다).

1. 기본 단계 `HM_DELIVERY_LEVEL`:
   - `pr` — PR까지. 병합·배포는 사람이 한다 (직접 리뷰하고 싶은 사람)
   - `merge` — 저장소 호스트의 병합 조건이 맞으면 러너가 병합하고 병합 커밋의 원격 CI까지 본다
   - `deploy` — `merge`에 더해 저장소에 있는 배포 확인·스모크 명령까지. 저장소에 그 명령이 없으면 `merge`까지 하고 결과에 밝힌다
2. 저장소마다 다르게 하고 싶으면 `HM_DELIVERY_LEVEL_REPOS="<project_id>=<단계>,…"`로 덮어쓴다. `project_id`는 저장소 `.ai-harness/harness.json`의 `project_id`(없으면 origin 저장소 이름)이며, 현재 저장소에서 고르는 중이면 그 값을 읽어 제안한다.
3. 병합 조건·방식은 묻지 않는다 — 러너가 저장소 호스트 설정을 따른다. 설정 파일에 예전 `HM_MERGE_REQUIRE`·`HM_MERGE_MIN_APPROVALS`·`HM_MERGE_METHOD`가 남아 있으면 더 이상 쓰이지 않는다고 알리고, 사용자가 동의하면 그 줄을 지운다.

`merge`·`deploy`를 고르면 다음을 함께 알린다.
- 병합 조건은 저장소 호스트 규칙이다. 러너는 병합 직전에 기준 브랜치의 보호 규칙을 읽어 필수 승인 수·필수 체크를 조건으로 쓰고, 병합 방식은 저장소가 허용한 방식(GitHub)·기본 전략(Bitbucket)을 쓴다. **보호가 없는 저장소는 승인 없이 병합한다** — 사람 리뷰를 거치게 하려면 기준 브랜치에 필수 승인을 걸어야 한다.
- 보호 규칙을 읽을 수 없으면 병합하지 않고 사람에게 넘긴다. GitHub 예전 브랜치 보호와 Bitbucket branch restrictions는 저장소 관리자 권한이 있어야 읽히므로, 권한이 없으면 GitHub 규칙 세트로 보호하거나 직접 병합한다.
- 무인 실행(자동 harvest·sync 등)은 이 설정으로 병합하지 않는다.
- 기준 브랜치·배포·스모크 명령은 저장소 사실이라 `/harness-init`에서 PR로 바꾼다.
- 병합 커밋의 원격 CI를 기다릴지도 고를 수 있다(`HM_TARGET_CI`, 저장소별 `HM_TARGET_CI_REPOS="<project_id>=wait|notify,…"`가 우선). `wait`(기본, 줄 없음과 같다)는 끝날 때까지 기다린다. `notify`는 기다리지 않고 한 번만 읽어, 실패가 이미 보이면 사람에게 넘기고 진행 중이면 런을 끝낸 뒤 분리 감시가 실패를 progress.log `ALERT:`·런 상태 `alerts`·데스크톱 알림으로 알린다(`HM_DESKTOP_NOTIFY=0`이면 데스크톱 알림만 끈다). GitHub 러너를 배정받지 못한 실패뿐이면 분리 감시가 실패한 job만 최대 2번 다시 돌리고, 그래도 못 받으면 미확인으로 알린다. 묻고 고르지 않으면 건드리지 않는다. 그 밖의 값이면 러너가 시작하지 않는다.

### 8-2. 보드에서 권한 요청 답하기 (선택)

`/ai-harness:board`(Harness Board)에서 다른 세션의 권한 요청을 허용/거부하려면 Claude Code PermissionRequest 훅이 필요하다. **묻지 않고 연결하지 않는다.** 현재 상태를 먼저 본다:

```bash
$ROOT/scripts/board/board.sh hook status
```

`installed`면 연결돼 있다고 알리고 끌지 묻는다. `others`에 다른 경로의 `permission-hook.py`가 있으면(예전에 손으로 둔 보드 훅) 그 줄을 보여 주고, 두 훅이 같은 요청을 함께 받는다는 것을 알린다 — 지울지는 사용자가 정하고, 지운다면 사용자가 직접 `~/.claude/settings.json`에서 뺀다.

물을 때 함께 알린다.
- 보드가 떠 있고 최근 30분 안에 누군가 보드를 본 경우에만 요청을 보드로 넘긴다. 보드가 꺼져 있으면 훅은 아무것도 출력하지 않아 평소처럼 터미널에서 묻는다.
- 보드는 사람이 누른 허용/거부만 돌려준다. 질문(AskUserQuestion)은 넘기지 않는다.
- Claude Code 전용이다(Codex에는 같은 훅이 없다).

고르면:

```bash
$ROOT/scripts/board/board.sh hook on    # 끄기: hook off
```

훅 파일을 `~/.ai-harness/board/bin/permission-hook.py`에 복사하고 `~/.claude/settings.json`에 PermissionRequest 항목(timeout 3600)을 더한다. 바꾸기 전 백업(`settings.json.bak-board-<시각>`)을 남기고 그 경로를 결과 `backup`으로 준다. `off`는 이 항목만 빼고 다른 훅·설정은 그대로 둔다. 새 세션부터 적용된다고 알린다.

### 8-3. 보드 런처 앱 (선택, macOS)

`/ai-harness:board`를 치지 않고 Finder·Launchpad·Spotlight에서 눌러 보드를 여는 앱이다. **묻지 않고 만들지 않는다.** macOS가 아니면 이 항목을 건너뛴다. 현재 상태를 먼저 본다:

```bash
$ROOT/scripts/board/board.sh launcher status
```

`installed`면 설치돼 있다고 알리고 지울지 묻는다. 물을 때 함께 알린다.
- 누르면 보드가 떠 있으면 그 화면을, 없으면 띄워서 앱 창 하나에 연다(브라우저 탭을 새로 열지 않는다). 열지 못하면 이유를 대화상자로 보인다.
- 앱은 보드가 떠 있는 동안 Dock에 남는다. Dock 아이콘을 다시 누르면 그 창을 앞으로 가져오고, 창을 닫거나 앱을 종료하면 보드 서버도 꺼진다. 보드가 다른 이유로 꺼지면 앱도 따라 끝난다. 실행 로그·리포트 링크는 앱 안의 새 창으로, 외부 링크는 기본 브라우저로 열린다.
- 창 앱은 설치 때 `swiftc`(Xcode Command Line Tools)로 만든다. 없으면 누를 때마다 브라우저로 여는 AppleScript 앱을 대신 설치한다 — `xcode-select --install` 뒤 다시 `install`하면 창 앱으로 바뀐다.
- 플러그인을 업데이트해도 다시 설치할 필요가 없다 — 앱은 열 때마다 가장 새 설치본을 찾고, 창 앱 소스가 바뀌었으면 보드를 열 때 백그라운드에서 다시 만든다(다음 실행부터 적용).
- 앱은 이 셋업을 돌린 셸의 PATH(`jq`·`python3`·`claude` 위치)를 기억한다. 이 도구들을 옮겼으면 다시 설치한다. 자동 종료 시간을 바꾸려면 `BOARD_IDLE_EXIT=<분>`을 붙여 설치한다.
- 보드 서버는 보는 사람이 30분 없으면 스스로 꺼진다(`BOARD_IDLE_EXIT`).

고르면:

```bash
$ROOT/scripts/board/board.sh launcher install    # 지우기: launcher remove
```

`~/Applications/Harness Board.app`(`swiftc`로 만든 창 앱, 없거나 빌드에 실패하면 `osacompile`로 만든 AppleScript 앱. 아이콘 포함. `launcher status`의 `kind`가 `window`/`applet`)과 `~/.ai-harness/board/bin/open-board`를 만든다. 같은 이름의 다른 앱이 있으면 건드리지 않고 멈춘다. v0.77.0에 만든 앱(Dock에 남지 않는 앱)은 다시 `install`하면 바뀐다.

### 8-4. 내 일정 — 구글 캘린더 연결 (선택)

보드의 '내 일정' 화면에 구글 캘린더 일정을 보이려면 보드(`/ai-harness:board`)의 **내 일정 → 연결한 곳**에서 구글 캘린더의 [연결]을 누르고, 열린 브라우저에서 계정을 골라 허용하면 된다. 따로 준비할 것은 없다 — 플러그인에 공용 데스크톱 OAuth 클라이언트가 들어 있고, 중개 서버 없이 이 PC가 구글과 바로 토큰을 주고받으며 토큰은 이 PC에만 남는다(`docs/privacy.md`). 권한은 `calendar.readonly` 하나다.

- 회사·개인처럼 **계정이 여럿**이면 연결한 뒤 같은 자리의 [계정 추가]로 하나씩 더한다. 구글 캘린더에서 "표시"로 고른 캘린더(팀 공유 캘린더 포함)의 오늘부터 7일 일정이 계정을 합쳐 보이고, 두 계정이 같은 캘린더를 보면 한 번만 보인다. 계정마다 [끊기]가 있다 — 그 계정의 토큰을 이 PC에서 지우고 구글 쪽 권한도 철회를 시도한다.
- 동의 화면에 "확인되지 않은 앱" 경고가 보이면 구글의 앱 검증이 아직 끝나지 않았다는 뜻이다. 앱 이름이 ai-harness 보드인지 확인한 뒤 "고급 → 계속"으로 넘긴다. 검증 전에는 공용 클라이언트로 처음 연결할 수 있는 사용자가 구글 정책상 100명까지다 — 넘어서 막히면 아래처럼 직접 만든 클라이언트를 쓴다.
- **직접 만든 클라이언트를 쓰고 싶으면**(회사 정책상 외부 앱을 막았거나 자기 프로젝트로 쓰고 싶을 때) 사용자가 원할 때만 아래를 안내한다. **대신 실행하거나 값을 묻지 않는다** — 구글 계정 로그인·약관 동의·파일 내려받기는 사용자가 한다.
  1. [Google Cloud 콘솔](https://console.cloud.google.com/)에서 프로젝트를 만들고 **Google Calendar API**를 사용 설정한다.
  2. OAuth 동의 화면에서 사용자 유형 **외부**, 범위 `https://www.googleapis.com/auth/calendar.readonly` 하나. 게시 상태가 테스트이면 갱신 토큰이 7일 뒤 만료되므로 자기만 쓰면 프로덕션으로 게시한다.
  3. 애플리케이션 유형 **데스크톱 앱**으로 OAuth 클라이언트를 만들고 JSON을 `~/.ai-harness/google-oauth-client.json`에 둔 뒤 `chmod 600`. 이 파일이 있으면 공용 클라이언트 대신 이것을 쓴다. 저장소·채팅에 붙이지 않는다.
  4. 클라이언트를 바꾼 뒤에는 이미 연결한 계정을 끊고 다시 연결한다(토큰은 발급한 클라이언트로만 갱신된다).

같은 화면의 할 일은 보드 입력 칸이나 `$ROOT/scripts/board/board.sh todo add <내용>`으로 적는다.

### 8-5. Gradle 테스트 JVM headless (선택, macOS)

Gradle 테스트·`JavaExec` JVM에 `java.awt.headless=true`를 주는 전역 init script다. 사용자 전역 Gradle 설정을 바꾸므로 **묻지 않고 설치하지 않는다.** 현재 상태를 먼저 본다:

```bash
$ROOT/scripts/setup.sh gradle-headless status
```

`eligible`이 false면(macOS가 아니거나, Gradle 홈(`GRADLE_USER_HOME` 또는 `~/.gradle`)도 JDK도 없음) 이 항목을 건너뛴다. 상태별로:
- `absent` — 설치할지 묻는다. `outdated` — 갱신할지 묻는다(손대지 않은 사본이라 안전하다).
- `current` — 설치돼 있다고 알리고 지울지 묻는다.
- `foreign`(표식 없는 같은 이름 파일·디렉터리·링크)·`modified`(설치한 사본을 고침) — 손대지 않는다고 알리고 묻지 않는다. `install`·`remove`도 이 파일을 건너뛴다.

물을 때 함께 알린다.
- 왜 필요한가: macOS에서 `java.awt`를 건드리는 테스트 JVM(흔히 Apache POI 엑셀 테스트의 폰트 측정)은 GUI 앱으로 등록돼 Dock에 Java 아이콘이 뜨고 포커스를 가져간다. 에이전트가 여러 worktree에서 `./gradlew test`를 동시에 돌리면 아이콘이 쌓이고, 다른 창에서 입력하던 중 포커스를 뺏긴다.
- `~/.gradle/gradle.properties`의 `org.gradle.jvmargs`는 프로젝트 값(`-Xmx` 등)을 덮어써서, `JAVA_TOOL_OPTIONS`는 모든 JVM에 `Picked up ...` 줄을 찍어서 쓰지 않는다. init script는 테스트·`JavaExec` 태스크에만 시스템 속성을 더한다.
- 새로 뜨는 Gradle 데몬부터 적용된다. 이미 떠 있는 데몬에서 그대로면 프로젝트에서 `./gradlew --stop` 뒤 다시 돌린다.

고르면:

```bash
$ROOT/scripts/setup.sh gradle-headless install    # 지우기: gradle-headless remove
```

`${GRADLE_USER_HOME:-~/.gradle}/init.d/ai-harness-headless.gradle`을 만든다. 첫 줄 `// ai-harness:managed gradle-headless sha256=<본문 해시>`가 ai-harness가 관리한다는 표식이다. 결과 `action`은 `installed`·`updated`·`unchanged`·`removed`·`absent`, 건너뛰면 `skipped`와 `detail`(`foreign`/`modified`). `remove`는 이 파일만 지우고 `init.d`는 둔다.

### 8-5b. 상태 표시줄 러너 요약 (선택, 기본 꺼짐, Claude Code 전용)

조율 세션의 Claude Code 상태 표시줄 앞에 진행 중·대기 중인 러너 요약(`workflow-driver.sh ps --line`, 예: `▶ #809 deliver 4m · 1m 전 | <원래 상태 표시줄>`)을 붙인다. `~/.claude/settings.json`의 `statusLine`을 바꾸므로 **묻지 않고 켜지 않는다.** mod를 켠 Claude Code에는 같은 정보를 보이는 러너 옆 패널(`/runs`)이 이미 있으므로 권하지 않고, 패널을 쓸 수 없는 환경에서 러너를 여러 개 띄워 두고 조율하는 사용자에게만 권한다.

```bash
bash $ROOT/scripts/runner-statusline.sh on      # 끄기: off · 상태: status
```

- `on`은 지금 `statusLine.command`를 `~/.ai-harness/runner-statusline/statusline.orig`에 보관하고 고정 경로 shim으로 바꾼다. 다른 키는 그대로 두고, `refreshInterval`이 없으면 30초를 넣는다(`off`는 자기가 넣은 값만 지운다). 플러그인을 업데이트해도 SessionStart가 shim을 지금 설치 경로로 다시 쓴다.
- `off`는 원래 명령으로 되돌린다. 원래 상태 표시줄이 없었으면 `statusLine`을 지운다.
- 켜 두면 요약과 원래 줄 사이에 지금 세션의 Claude 계정 이메일(`${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json`) 칸이 붙는다 — `러너 요약 | 계정 | 원래 출력`. 원래 줄에 같은 이메일이 있으면 붙이지 않고, `~/.ai-harness/config`의 `HM_STATUSLINE_ACCOUNT=0`으로 끈다.
- handsfree 상태 표시줄(`handsfree statusline`)·계정 사용량 기록기(`account-local.sh install`, 8-6)와 같이 쓸 수 있다. 어느 순서로 켜고 꺼도 서로의 원본을 덮지 않는다 — 그 래퍼 아래에 끼어 있을 때 `off`하면 그 래퍼의 원본에서만 빠진다. 정체를 모르는 다른 래퍼가 위에 있으면 `off`는 settings를 건드리지 않고 요약만 끈다(통과 모드). 그 래퍼를 먼저 해제한 뒤 다시 `off`한다.

### 8-6. Claude 계정 자동 전환 안내

지원하는 세션 호스트가 있는지만 본다. **묻지 않고 켜지 않는다.**

```bash
python3 $ROOT/scripts/board/account_switch.py detect    # {"supported": true|false, "host": ..., "capabilities": [...]}
```

`supported`가 `true`일 때만 마무리 요약에 "Claude 계정 자동 전환을 보드 하네스 설정에서 켤 수 있다(하네스 설정 → 개인). 켜면 개인 설정 `HM_RUNNER_LIMIT_ACCOUNT_RETRY=1`도 같이 권장한다(한도에 걸린 노드를 리셋까지 기다리지 않고 다른 계정으로 바로 다시 돎)" 한 줄을 넣는다. `false`이거나 명령이 실패하면 이 항목은 아무 말도 하지 않는다. 지원 호스트는 Orca와 자체 계정 제공자(계정을 하나 이상 등록했을 때)다.

**'다른 계정 세션' 확인 창 끄기** — `supported`가 `true`일 때만 동작과 위험을 알리고 **켤지 묻는다.** 묻지 않고 켜지 않는다.

- 동작: 자동 전환 뒤 다른 계정이 시작한 세션에 말을 걸면 Claude Code가 "다른 계정 세션" 확인 창(`This session belongs to another account`)을 띄운다. 끄면 창이 뜨지 않고 같은 세션을 지금 계정으로 이어 간다. Claude 설정(`~/.claude/settings.json`)과 계정 폴더마다 `settings.json`의 `env`에 `CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1` 하나만 넣는다.
- 위험: 대화 기록이 다른 계정(조직이 다르면 그 조직 관리자)에게 동의 없이 넘어간다. Claude Code 공식 문서에 없는 설정이라 업데이트로 동작이 바뀔 수 있다.
- "예"일 때만 실행한다. 깨진 `settings.json`이 있으면 아무 파일도 바꾸지 않고 exit 1로 그 경로를 알리므로, 그 경로를 사용자에게 보여 준다:

  ```bash
  python3 $ROOT/scripts/board/account_switch.py dialog on
  ```
- "아니오"면 켜지 않고, 자동 전환 뒤 뜨는 창은 확인 창 감시가 계속 처리한다고(같은 조직일 때만 복사 후 계속을 고름) 안내한다.
- 되돌리기: `python3 $ROOT/scripts/board/account_switch.py dialog off`(값이 `1`인 이 키만 지움) 또는 보드 하네스 설정 → 개인의 '다른 계정 세션 확인 창 끄기'를 끈다. 상태는 `dialog status`로 본다.
- 'auto mode를 기본으로?' 권유 창 키(#1103)는 묻지 않는다 — 자동 전환이 켜지면 실행기가 `.claude.json`마다 넣는다(기본 권한 모드는 그대로). 끄기는 `HM_ACCOUNT_SWITCH_AUTO_NOTICE=0`, 되돌리기는 `account_switch.py notice off`.

Orca가 없는 사용자가 계정 여러 개를 쓰고 싶다고 먼저 말한 경우에만 자체 계정 제공자를 안내한다: `bash $ROOT/scripts/account-local.sh install`(셸 rc에 PATH 블록을 더하고 `statusLine`을 사용량 기록기로 감싸므로 **사용자가 직접 실행하게 하고 대신 실행하지 않는다**), 그다음 보드 하네스 설정 → 개인에서 계정 등록, 계정마다 `CLAUDE_CONFIG_DIR=<계정 폴더> claude` 뒤 `/login`. 제거는 `account-local.sh uninstall`. 상세는 `docs/configuration.md#account-local`.

### 8-7. 덮어도 계속 돌리기 keep-awake (선택, macOS)

러너가 도는 동안, 그리고 무인 자동화를 켜 둔 동안 노트북 덮개를 닫아도 잠들지 않게 한다. 시스템 sudoers에 규칙을 더하므로 **묻지 않고 설치하지 않는다.** 현재 상태를 먼저 본다:

```bash
$ROOT/scripts/setup.sh keep-awake status
```

macOS가 아니면(`지원하지 않습니다` 안내) 이 항목을 건너뛴다 — Linux·Windows는 지원하지 않는다. `installed`가 true면 설치돼 있다고 알리고 지울지만 묻는다.

물을 때 함께 알린다.
- 동작: LaunchAgent가 60초마다 살아 있는 러너를 세어, 하나라도 돌면 `pmset -a disablesleep 1`을 건다. 러너가 없어도 무인 자동화 설정(`HM_ISSUE_AUTO`·`HM_HARVEST_AUTO`·`HM_SYNC_AUTO`·`HM_AUTOFIX_AUTO`·`HM_RELEASE_AUTO`·`HM_DIGEST` 중 하나가 `1`)이 켜져 있고 정기 실행 LaunchAgent(`com.ai-harness.backfill`)가 등록돼 있으면 유지한다 — 자동화의 새 러너를 그 정기 실행이 띄우기 때문이다. 둘 다 아니면 `0`으로 되돌린다(최대 60초 늦다). `status`의 `scheduled`가 자동화 유지 조건을 보인다. `caffeinate`는 덮개 닫기 잠자기를 막지 못해 root 권한이 필요한 `pmset`을 쓴다.
- 허용 범위: `/etc/sudoers.d/ai-harness-keep-awake`에 아래 두 명령만 비밀번호 없이 허용한다(`visudo -cf` 검증 뒤 0440 root:wheel로 설치).
  - `/usr/bin/pmset -a disablesleep 0`
  - `/usr/bin/pmset -a disablesleep 1`
- 안전장치: 배터리가 20% 미만(`HM_KEEP_AWAKE_MIN_BATTERY`)이거나 `pmset -g therm`에 과열 경고가 있으면 러너가 돌거나 자동화가 켜져 있어도 되돌린다. 재부팅·감시 중단 뒤 로그인하면 남은 설정을 정리하고, 유지할 이유가 있으면 새 부팅 기준으로 다시 건다. ai-harness가 켠 것만 끄고 다른 도구가 켠 설정은 건드리지 않는다.

고르면 sudo 비밀번호가 필요하므로 **사용자가 자기 터미널에서 직접 실행하게 안내하고 에이전트가 대신 실행하지 않는다:**

```bash
bash $ROOT/scripts/setup.sh keep-awake install    # 지우기: bash $ROOT/scripts/setup.sh keep-awake remove
```

결과 `action`은 `installed`·`updated`·`unchanged`·`removed`·`absent`, 같은 이름의 표식 없는 파일이 있으면 `skipped`와 `detail` `foreign`(건드리지 않는다). `remove`는 켜 둔 설정을 되돌리고 LaunchAgent와 ai-harness가 설치한 sudoers 조각만 지운다. 상세는 `docs/configuration.md#keep-awake`.

## 디자인 스킬 (`design`)

ai-harness는 디자인 데이터셋을 담지 않고 절차만 둔다. 빈자리를 채우는 외부 디자인 스킬은 `catalog/design-skills.json`이 원본 저장소·고정 커밋·라이선스·실행 스크립트 검토 결과를 적고, 어느 작업에서 어느 스킬이 주도하는지는 디자인 스킬 지도(`$ROOT/templates/ui-review/references/design-skills.md`)가 정한다. 위 기본 카탈로그와 달리 사본을 들고 있지 않고 **원본 저장소의 고정 커밋에서 받는다**. 예외로 작고 안정적인 3종(`web-design-guidelines`·`emil-design-eng`·`design-system-patterns`)은 ai-harness에 고정 사본으로 내장돼 있어(`builtin: "ai-harness"`) 설치하지 않는다.

1. 현재 상태:
   ```bash
   $ROOT/scripts/setup.sh design list
   ```
   스킬마다 `bundle`(`core` 필수 / `extra` 선택), `summary`, `license`, `source`(저장소·커밋), `review`(실행하는 것·네트워크), `overlaps`(하네스 스킬이 대체하는 부분), `status.claude`·`status.codex`가 나온다. 상태는 위 표에 셋이 더 있다: `builtin`(그 도구에 내장 — 설치 불필요), `unavailable`(이 도구엔 대응 없음), `manual`(고정할 원본을 확인하지 못해 setup이 설치하지 않음 — `note`의 공식 경로로 직접 설치), `superseded`(setup이 예전에 받은 사본인데 이제 ai-harness에 내장됨 — `absorbed`가 내장 위치). `builtin`이 `ai-harness`인 항목에 같은 이름 폴더가 있으면 setup이 기록한 사본만 `superseded`이고, 고친 사본은 `modified`, 사용자가 직접 둔 폴더는 `foreign`이고 `conflict`에 도구별 안내가 붙는다. `outdated`는 카탈로그의 고정 커밋이 바뀌었다는 뜻이다.
2. 표로 보여 준다: 스킬 · 묶음 · 하는 일 · 라이선스 · 실행하는 것/네트워크 · Claude/Codex 상태. `review.network`에 외부 호출이 있으면 그 줄을 그대로 보여 준다.
3. 고르게 한다. 기본 선택은 `core`. 내장 항목은 고를 대상에서 빼고 "내장"으로만 표시한다. `superseded`가 있으면 "이제 내장이라 지워도 된다"고 알리고 `design remove`를 권한다 — `web-design-guidelines`의 예전 사본은 실행할 때마다 원격 규칙을 받으므로 특히 권한다. 사용자가 고르지 않으면 지우지 않는다. `conflict`가 있으면 그 문구를 그대로 보여 준다 — 직접 둔 폴더라 setup이 지우지 않으며, 옛 `web-design-guidelines`는 실행할 때마다 원격 규칙을 받으니 필요하면 사용자가 직접 정리한다. 하네스 스킬이 이미 대체하는 것(`overlaps`)은 "대부분 대체됨"으로 표시한다. 도구는 2단계와 같은 규칙.
4. 설치·제거:
   ```bash
   $ROOT/scripts/setup.sh design install --tool <claude|codex|both> <core|extra|all|이름>...
   $ROOT/scripts/setup.sh design remove --tool <claude|codex|both> <이름>...
   ```
   결과 `action`은 위와 같고 `builtin`(내장 — `--replace`여도 받지 않음)·`failed`(`detail`에 git 오류나 SKILL.md 확인 실패)가 더 있다. `superseded` 사본은 `remove`가 지우고, 고친 사본(`modified`)은 `--force`일 때만 백업 후 지운다. `foreign`·`modified` 처리와 `--replace`·`--force` 규칙은 3단계와 같다 — 사용자가 직접 깐 같은 이름 스킬은 명시 없이 바꾸지 않는다.
5. 외부 디자인 스킬은 SessionStart가 자동 갱신하지 않는다(설치할 때만 네트워크를 쓴다). 카탈로그의 고정 커밋이 바뀌어 `outdated`가 되면 `design install`을 다시 실행해 갱신한다.

## 9. 마무리

```bash
$ROOT/scripts/setup.sh done
```

셋업을 마쳤다고 기록한다. 이후 SessionStart는 카탈로그에 새 스킬이 추가됐을 때만 다시 안내한다. 사용자가 아무것도 설치하지 않았어도 실행한다.

끝으로 설치·제거·건너뛴 스킬, 연결 확인 결과, 저장한 사용자 규칙 파일, 켠 옵션을 짧게 요약한다. 새로 저장한 접속 정보는 새 세션(Codex는 새 셸)부터 스킬에서 쓰인다고 알린다.
