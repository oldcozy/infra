#!/bin/sh
# WSL 안에서 바깥 주소 몇 곳에 IPv4로 붙어 본다(watchdog.cmd가 1분마다 부름, WSL 기본 사용자).
#   쓰는 법: sh outbound-check.sh <붙기 제한 초> <전체 제한 초> <주소>...
#   출력: 주소마다 HTTP 코드를 한 줄에 빈칸으로(예: "200 421 200"). 못 닿으면 000.
# HTTP 코드가 나오면(401·421 같은 것도) "닿은 것"이다. 응답 내용은 보지 않는다.
# 12-12 10:44 WSL 바깥 통로(virtioproxy)가 꼬였을 때 Windows는 멀쩡했고 WSL만 목적지별로 막혔다(HANDOFF 5-9).
# 그것을 watchdog이 가리게 Windows(curl.exe -4)와 같은 주소를 같은 방법으로 본다. 주소를 한꺼번에(동시에) 불러 오래 안 걸리게 한다.
# 끝 코드는 늘 0이다. 바깥이 막혀 못 닿은 곳은 000을 낸다.
# 이 스크립트가 스스로 못 잰 경우(임시 폴더를 못 만듦·curl이 없음·결과 파일이 없음)는 아무것도 내지 않는다:
#   000을 내면 watchdog이 "WSL 바깥 꼬임"으로 세어 WSL을 다시 켤 수 있으므로, 빈 출력 = "못 읽음"(watchdog은 세지 않음)으로 둔다.
set -u
conn=${1-3}
max=${2-5}
[ "$#" -ge 2 ] && shift 2
case $conn in ''|*[!0-9]*) conn=3 ;; esac
case $max in ''|*[!0-9]*) max=5 ;; esac

[ "$#" -gt 0 ] || { echo; exit 0; }
command -v curl >/dev/null 2>&1 || exit 0
command -v timeout >/dev/null 2>&1 || exit 0
tmp=$(mktemp -d "${TMPDIR:-/tmp}/outbound.XXXXXX" 2>/dev/null) || exit 0
[ -n "$tmp" ] && [ -d "$tmp" ] || exit 0
i=0
for u in "$@"; do
  i=$((i + 1))
  (
    c=$(timeout $((max + 2)) curl -4 -s -o /dev/null --connect-timeout "$conn" -m "$max" -w '%{http_code}' "$u" 2>/dev/null)
    echo "$c" > "$tmp/$i"
  ) &
done
wait

out=
i=0
for _ in "$@"; do
  i=$((i + 1))
  # 결과 파일이 없음 = 잴 프로세스가 결과를 못 남김(스스로 못 잼) → 아무것도 내지 않는다
  [ -f "$tmp/$i" ] || { rm -rf "$tmp"; exit 0; }
  c=$(cat "$tmp/$i" 2>/dev/null)
  case $c in [0-9][0-9][0-9]) ;; *) c=000 ;; esac
  out="$out $c"
done
rm -rf "$tmp"
echo "${out# }"
exit 0
