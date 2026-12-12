#!/usr/bin/env bash
set -euo pipefail
# 화면 밖 동작 검증 헬퍼(#974): 그래프 러너의 behavior_review 노드가 앱을 띄우고(start), Doctor를 돌리고(doctor),
# HTTP 진입점(http)·CLI 진입점(cli)을 실행해 증거를 남기고, 끝에 앱을 정리(stop)하는 공통 손잡이다.
# 증거는 모두 --dir(실행 디렉터리 아래 증거 폴더)에 쓰고 저장소는 건드리지 않는다. HTTP는 루프백 대상만 보낸다 — 외부 호스트로 요청이 새지 않게.
#   start  --dir <ev> [--ready-url URL] [--timeout N] -- cmd...   앱을 자기 프로세스 그룹으로 띄워 <ev>/app.pid·app.log를 남기고 준비될 때까지 기다린다.
#                                                                준비 URL이 응답하지 않거나 앱이 먼저 끝나면 띄운 그룹을 끄고 exit 1.
#                                                                시간 초과 때는 app.log 끝부분(20줄)을 stderr로 함께 낸다.
#   doctor --dir <ev> -- cmd...                                  점검 명령의 출력(stdout+stderr)과 종료 코드를 <ev>/doctor.out·doctor.exit에 남긴다.
#   http   --dir <ev> --name <id> --method M --url URL [--data-file F] [--header H]... [--timeout N]
#                                                                <ev>/<id>/request.txt·response.headers·response.body·status. 루프백이 아닌 URL은 보내지 않고 exit 2,
#                                                                연결 실패는 status 000과 exit 1.
#   cli    --dir <ev> --name <id> -- cmd...                      <ev>/<id>/command.txt·stdout·stderr·exit_code. 명령이 실패해도 헬퍼는 0으로 끝난다.
#                                                                저장 값을 다시 읽는 조회는 --name <id>.stored로 남긴다.
#   stop   --dir <ev> [--grace N]                                app.pid의 프로세스 그룹에 TERM, 유예(기본 5초) 뒤 KILL을 보내고 남은 프로세스가 없으면 0, 있으면 1.
# 인자 오류는 사용법과 exit 2.

usage() {
  cat >&2 <<'EOF'
usage:
  behavior-probe.sh start  --dir <evidence-dir> [--ready-url URL] [--timeout N] -- command...
  behavior-probe.sh doctor --dir <evidence-dir> -- command...
  behavior-probe.sh http   --dir <evidence-dir> --name <id> --method METHOD --url URL [--data-file FILE] [--header 'Name: value']... [--timeout N]
  behavior-probe.sh cli    --dir <evidence-dir> --name <id> -- command...
  behavior-probe.sh stop   --dir <evidence-dir> [--grace N]
EOF
  exit 2
}

LOOPBACK_RE='^https?://(localhost|127\.[0-9]+\.[0-9]+\.[0-9]+|\[::1\])(:[0-9]+)?([/?#].*)?$'

(($# > 0)) || usage
action="$1"
shift
case "$action" in start | doctor | http | cli | stop) ;; *) usage ;; esac

dir="" name="" method="" url="" data_file="" ready="" timeout="" grace=5
headers=()
cmd=()
while (($#)); do
  case "$1" in
    --dir | --name | --method | --url | --data-file | --header | --ready-url | --timeout | --grace)
      (($# >= 2)) || usage
      case "$1" in
        --dir) dir="$2" ;;
        --name) name="$2" ;;
        --method) method="$2" ;;
        --url) url="$2" ;;
        --data-file) data_file="$2" ;;
        --header) headers+=("$2") ;;
        --ready-url) ready="$2" ;;
        --timeout) timeout="$2" ;;
        --grace) grace="$2" ;;
      esac
      shift 2 ;;
    --) shift; cmd=("$@"); break ;;
    *) usage ;;
  esac
done

[[ -n "$dir" ]] || usage
[[ -z "$timeout" || "$timeout" =~ ^[1-9][0-9]*$ ]] || usage
[[ "$grace" =~ ^[0-9]+$ ]] || usage
case "$action" in
  start | doctor | cli) ((${#cmd[@]} > 0)) || usage ;;
  *) ((${#cmd[@]} == 0)) || usage ;;
esac
if [[ "$action" == http || "$action" == cli ]]; then
  # id는 증거 하위 폴더 이름이 된다. 경로 구분자·..로 증거 폴더 밖에 쓰지 못하게 한다.
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$name" != *..* ]] || usage
fi
mkdir -p "$dir"

group_alive() { kill -0 -- "-$1" 2>/dev/null; }

stop_group() { # pgid grace → 그룹이 남지 않았으면 0
  local pgid="$1" i
  group_alive "$pgid" || return 0
  kill -TERM -- "-$pgid" 2>/dev/null || true
  for ((i = 0; i < $2 * 10; i++)); do
    group_alive "$pgid" || return 0
    sleep 0.1
  done
  kill -KILL -- "-$pgid" 2>/dev/null || true
  for ((i = 0; i < 20; i++)); do
    group_alive "$pgid" || return 0
    sleep 0.1
  done
  return 1
}

http_code() { # url max-time → HTTP status(응답이 없으면 000). 사용자 curlrc·프록시 환경을 쓰지 않는다.
  curl -q -s --noproxy '*' -o /dev/null -w '%{http_code}' --max-time "$2" "$1" 2>/dev/null || true
}

case "$action" in
  start)
    if [[ -n "$ready" ]]; then
      [[ "$ready" =~ $LOOPBACK_RE ]] || { printf 'refused: the ready URL is not a loopback address: %s\n' "$ready" >&2; exit 2; }
    fi
    if [[ -f "$dir/app.pid" ]] && group_alive "$(<"$dir/app.pid")"; then
      printf 'an app started in %s is still running (process group %s); stop it first\n' "$dir" "$(<"$dir/app.pid")" >&2
      exit 1
    fi
    # 자기 프로세스 그룹(job control)으로 띄워 stop이 dev 서버의 worker까지 그룹째 끌 수 있게 한다.
    set -m
    "${cmd[@]}" >"$dir/app.log" 2>&1 </dev/null &
    pgid=$!
    set +m
    printf '%s\n' "$pgid" >"$dir/app.pid"
    limit="${timeout:-30}"
    SECONDS=0
    while :; do
      if ! group_alive "$pgid"; then
        printf 'the app exited before it was ready; see %s/app.log\n' "$dir" >&2
        exit 1
      fi
      if [[ -z "$ready" ]]; then
        # 준비 URL이 없으면 곧바로 죽지 않는지만 본다.
        ((SECONDS >= 1)) && break
      else
        code="$(http_code "$ready" 2)"
        [[ -z "$code" || "$code" == 000 ]] || break
      fi
      if ((SECONDS >= limit)); then
        stop_group "$pgid" "$grace" || true
        printf 'the app was not ready within %ss (%s); stopped it; see %s/app.log\n' "$limit" "${ready:-no ready URL}" "$dir" >&2
        printf -- '--- last lines of %s/app.log ---\n' "$dir" >&2
        if [[ -s "$dir/app.log" ]]; then
          tail -n 20 "$dir/app.log" >&2 || true
        else
          printf '(app.log is empty)\n' >&2
        fi
        exit 1
      fi
      sleep 0.2
    done
    printf 'started process group %s; log: %s/app.log\n' "$pgid" "$dir"
    ;;
  doctor)
    rc=0
    "${cmd[@]}" >"$dir/doctor.out" 2>&1 </dev/null || rc=$?
    printf '%s\n' "$rc" >"$dir/doctor.exit"
    printf 'doctor exit %s; output: %s/doctor.out\n' "$rc" "$dir"
    ;;
  http)
    [[ "$method" =~ ^[A-Z]+$ && -n "$url" ]] || usage
    [[ "$url" =~ $LOOPBACK_RE ]] || { printf 'refused: not a loopback address (localhost, 127.x.x.x, [::1]): %s\n' "$url" >&2; exit 2; }
    [[ -z "$data_file" || -f "$data_file" ]] || { printf 'data file not found: %s\n' "$data_file" >&2; exit 2; }
    d="$dir/$name"
    mkdir -p "$d"
    {
      printf '%s %s\n' "$method" "$url"
      [[ ${#headers[@]} -eq 0 ]] || printf '%s\n' "${headers[@]}"
      if [[ -n "$data_file" ]]; then printf '\n'; cat "$data_file"; fi
    } >"$d/request.txt"
    args=(-q -sS --noproxy '*' -X "$method" -D "$d/response.headers" -o "$d/response.body" -w '%{http_code}' --max-time "${timeout:-30}")
    for h in ${headers[@]+"${headers[@]}"}; do args+=(-H "$h"); done
    [[ -z "$data_file" ]] || args+=(--data-binary "@$data_file")
    rc=0
    code="$(curl "${args[@]}" "$url")" || rc=$?
    [[ -n "$code" ]] || code=000
    printf '%s\n' "$code" >"$d/status"
    [[ -f "$d/response.headers" ]] || : >"$d/response.headers"
    [[ -f "$d/response.body" ]] || : >"$d/response.body"
    if ((rc != 0)) || [[ "$code" == 000 ]]; then
      printf 'request failed (curl exit %s); evidence: %s\n' "$rc" "$d" >&2
      exit 1
    fi
    printf 'HTTP %s; evidence: %s\n' "$code" "$d"
    ;;
  cli)
    d="$dir/$name"
    mkdir -p "$d"
    printf '%q ' "${cmd[@]}" | sed 's/ $//' >"$d/command.txt"
    printf '\n' >>"$d/command.txt"
    rc=0
    "${cmd[@]}" >"$d/stdout" 2>"$d/stderr" </dev/null || rc=$?
    printf '%s\n' "$rc" >"$d/exit_code"
    printf 'exit %s; evidence: %s\n' "$rc" "$d"
    ;;
  stop)
    [[ -f "$dir/app.pid" ]] || { printf 'nothing was started in %s\n' "$dir"; exit 0; }
    pgid="$(<"$dir/app.pid")"
    [[ "$pgid" =~ ^[1-9][0-9]*$ ]] || { printf 'invalid app.pid in %s\n' "$dir" >&2; exit 1; }
    if stop_group "$pgid" "$grace"; then
      printf 'stopped\n' >"$dir/app.stopped"
      printf 'process group %s stopped; nothing left\n' "$pgid"
    else
      printf 'processes left in group %s after KILL\n' "$pgid" | tee "$dir/app.stopped" >&2
      exit 1
    fi
    ;;
esac
