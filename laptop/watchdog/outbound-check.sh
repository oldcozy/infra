#!/bin/sh
# WSL 안에서 바깥 주소 몇 곳에 IPv4로 붙어 본다(watchdog.cmd가 1분마다 부름, WSL 기본 사용자).
#   쓰는 법: sh outbound-check.sh <붙기 제한 초> <전체 제한 초> <주소>...
#   출력: 주소마다 HTTP 코드를 한 줄에 빈칸으로(예: "200 421 200"). 못 닿으면 000.
# HTTP 코드가 나오면(401·421 같은 것도) "닿은 것"이다. 응답 내용은 보지 않는다.
# 12-12 10:44 WSL 바깥 통로(virtioproxy)가 꼬였을 때 Windows는 멀쩡했고 WSL만 목적지별로 막혔다(HANDOFF 5-9).
# 그것을 watchdog이 가리게 Windows(curl.exe -4)와 같은 주소를 같은 방법으로 본다. 주소를 한꺼번에(동시에) 불러 오래 안 걸리게 한다.
# 끝 코드는 늘 0이다(무엇을 못 해도 000을 낸다).
set -u
conn=${1-3}
max=${2-5}
[ "$#" -ge 2 ] && shift 2
case $conn in ''|*[!0-9]*) conn=3 ;; esac
case $max in ''|*[!0-9]*) max=5 ;; esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/outbound.XXXXXX" 2>/dev/null) || tmp=
i=0
for u in "$@"; do
  i=$((i + 1))
  [ -n "$tmp" ] || break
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
  c=
  [ -n "$tmp" ] && c=$(cat "$tmp/$i" 2>/dev/null)
  case $c in [0-9][0-9][0-9]) ;; *) c=000 ;; esac
  out="$out $c"
done
[ -n "$tmp" ] && rm -rf "$tmp"
echo "${out# }"
exit 0
