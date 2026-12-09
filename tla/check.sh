#!/usr/bin/env bash
# feature 러너 TLA+ 모델 검사(개발용, CI 밖). 사용법은 .claude/skills/feature-runner-model/SKILL.md.
#   bash tla/check.sh [cfg]       TLC로 cfg(기본 tla/FeatureRunner.cfg)를 검사하고 위반 속성과 반례를 한 줄씩 줄여 보인다
#   bash tla/check.sh --mutations 고장 변형(tla/FeatureRunner.mutations)마다 지정 속성이 깨지는지 본다
# TLC는 저장소에 넣지 않는다. TLA2TOOLS에 tla2tools.jar 경로를 주고, JDK 11+의 java를 쓴다.
set -u
TLC_VERSION=v1.8.0
TLC_URL="https://github.com/tlaplus/tlaplus/releases/download/$TLC_VERSION/tla2tools.jar"
TLC_SHA256=28db9aefb82351b746c3d87cfab58a9c82ae704ebcc9ee7544b79e68462d6f1b

here="$(cd "$(dirname "$0")" && pwd)"

if [[ -z "${TLA2TOOLS:-}" || ! -f "${TLA2TOOLS:-}" ]]; then
  cat >&2 <<EOF
check.sh: TLA2TOOLS가 tla2tools.jar를 가리키지 않습니다 (${TLA2TOOLS:-unset}).
저장소 밖에 고정 버전($TLC_VERSION)을 받아 두고 경로를 넘기세요:
  curl -fLo ~/.cache/tla2tools.jar $TLC_URL
  shasum -a 256 ~/.cache/tla2tools.jar   # $TLC_SHA256
  TLA2TOOLS=~/.cache/tla2tools.jar bash tla/check.sh
EOF
  exit 2
fi
command -v java >/dev/null || { printf 'check.sh: java가 없습니다 (JDK 11+ 필요)\n' >&2; exit 2; }
sum="$(shasum -a 256 "$TLA2TOOLS" 2>/dev/null | cut -d' ' -f1)"
[[ "$sum" == "$TLC_SHA256" ]] || printf 'check.sh: 경고 — %s는 고정 버전 %s가 아닙니다 (sha256 %s)\n' "$TLA2TOOLS" "$TLC_VERSION" "${sum:-?}" >&2

if [[ "${1:-}" == --mutations ]]; then
  shift
  exec python3 -I "$here/mutate.py" "$@"
fi

cfg_arg="${1:-$here/FeatureRunner.cfg}"
cfg="$(cd "$(dirname "$cfg_arg")" && pwd)/$(basename "$cfg_arg")"
[[ -f "$cfg" ]] || { printf 'check.sh: 설정 파일 없음: %s\n' "$cfg_arg" >&2; exit 2; }
meta="$(mktemp -d)"
cd "$here" || exit 2
java -XX:+UseParallelGC -cp "$TLA2TOOLS" tlc2.TLC -noGenerateSpecTE -workers 1 -metadir "$meta" -config "$cfg" FeatureRunner >"$meta/tlc.out" 2>&1
rc=$?
python3 -I "$here/summarize.py" <"$meta/tlc.out"
echo "tlc exit $rc (full output: $meta/tlc.out)"
exit $rc
