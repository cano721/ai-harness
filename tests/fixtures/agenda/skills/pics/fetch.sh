#!/usr/bin/env bash
# 가짜 어댑터(#691): 첨부 이미지(images)를 단 항목 3건. 이미지는 작은 단색 PNG·JPEG data URI다.
# 할 일 1(p1): detail과 이미지 2장. 할 일 2(p2): 이미지 1장만(detail 없음). 답할 것 1(p3): 이미지 4장과 svg 1장 → 화면에 3장.
set -euo pipefail
png1='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAMCAIAAADkharWAAAAFUlEQVR42mOo6FlFEmIY1TCqATsCAFF6QpCJ+vYTAAAAAElFTkSuQmCC'
png2='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAwAAAAQCAIAAACtAwlQAAAAFUlEQVR42mNYNa2CIGIYVTSqiDhFAM4jShC8V8C+AAAAAElFTkSuQmCC'
png3='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFklEQVR42mNoWtpOEmIY1TCqYfhqAACUnq4QEZpm6QAAAABJRU5ErkJggg=='
png4='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFklEQVR42mNY0LSAJMQwqmFUw/DVAAA7b8IQDyBhMQAAAABJRU5ErkJggg=='
jpg1='data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAEKADAAQAAAABAAAADAAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgADAAQAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMAAgICAgICAwICAwUDAwMFBgUFBQUGCAYGBgYGCAoICAgICAgKCgoKCgoKCgwMDAwMDA4ODg4ODw8PDw8PDw8PD//bAEMBAgICBAQEBwQEBxALCQsQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEP/dAAQAAf/aAAwDAQACEQMRAD8A6Siiiv0g+PP/2Q=='
svg='data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciLz4='
jq -cn --arg a "$png1" --arg b "$jpg1" '{id: "p1", kind: "todo", title: "첨부 사진을 보고 답하기", detail: "회의실 화이트보드 사진입니다.\n두 장을 확인해 주세요.", images: [$a, $b]}'
jq -cn --arg a "$png2" '{id: "p2", kind: "todo", title: "이미지만 있는 할 일", images: [$a]}'
jq -cn --arg a "$png1" --arg b "$png2" --arg c "$png3" --arg d "$png4" --arg s "$svg" \
  '{id: "p3", kind: "reply", title: "스크린샷 네 장이 온 메시지", from: "예시 동료", images: [$s, $a, $b, $c, $d]}'
