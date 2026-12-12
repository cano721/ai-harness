#!/usr/bin/env bash
# CHANGELOG.md에서 한 버전의 절만 꺼낸다. 릴리스 노트 발행과 오프라인 변경점 설명이 같은 출처를 쓴다.
# 본문에 없으면 같은 루트의 보관본 changelog/archive.md(release-prep.sh가 옮긴 옛 버전 절, #1039)에서 찾는다.
set -euo pipefail
# 문자열 비교·정렬은 바이트 순서로 한다(#1108): macOS 27의 en_US.UTF-8 정렬 규칙은 서로 다른 한글 문자열을 같게
# 비교해 awk ==·sort가 깨진다. 글자 처리(LC_CTYPE)는 그대로 두고 LC_COLLATE만 C로 — LC_ALL이 있으면 그 값을 항목별로 옮긴다.
if [[ -n "${LC_ALL:-}" ]]; then
  export LANG="$LC_ALL" LC_CTYPE="$LC_ALL" LC_MESSAGES="$LC_ALL" LC_NUMERIC="$LC_ALL" LC_TIME="$LC_ALL" LC_MONETARY="$LC_ALL"
  unset LC_ALL
fi
export LC_COLLATE=C

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-}"
CHANGELOG="${2:-$ROOT/CHANGELOG.md}"

if [[ -z "$VERSION" ]]; then
  printf 'usage: %s <version> [changelog path]\n' "${0##*/}" >&2
  exit 2
fi

VERSION="${VERSION#v}"
[[ -f "$CHANGELOG" ]] || { printf 'changelog not found: %s\n' "$CHANGELOG" >&2; exit 1; }

ARCHIVE="$(dirname "$CHANGELOG")/changelog/archive.md"

# 버전 머리부터 다음 "## " 머리(다음 버전·본문 끝 "## 이전 버전" 꼬리) 앞까지, 앞뒤 빈 줄은 뺀다.
extract() {
  awk -v version="$VERSION" '
    $0 ~ "^## v" version "( |$|\\()" { inside = 1; next }
    inside && /^## / { exit }
    inside { print }
  ' "$1" | sed -e '/./,$!d' | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}'
}

section="$(extract "$CHANGELOG")"
if [[ -z "$section" && -f "$ARCHIVE" ]]; then
  section="$(extract "$ARCHIVE")"
fi

if [[ -z "$section" ]]; then
  printf 'no changelog section for v%s\n' "$VERSION" >&2
  exit 1
fi

printf '%s\n' "$section"
