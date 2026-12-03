#!/bin/sh
# app-up.sh 시험: 가짜 docker로 돌린다(실제 컨테이너는 건드리지 않는다).
#   돌리는 법: sh laptop/watchdog/tests/app_up_test.sh      (Git Bash나 WSL)
# 가짜 docker는 받은 명령을 $tmp/calls에 적고, FAKE_IMAGES(compose가 쓰는 이미지), FAKE_HAVE(있는 이미지),
# FAKE_DOWN=1(docker 응답 없음), FAKE_NOCONFIG=1(config --images 실패), FAKE_UP_RC, FAKE_RESTART_RC로 답을 정한다.
set -u
here=$(cd "$(dirname "$0")" && pwd)
script="$here/../app-up.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/app"
cat > "$tmp/bin/docker" <<'FAKE'
#!/bin/sh
echo "$*" >> "$FAKE_CALLS"
case "$*" in
  version) [ -z "${FAKE_DOWN-}" ] ;;
  "compose config --images") [ -n "${FAKE_NOCONFIG-}" ] && exit 1; for i in ${FAKE_IMAGES-}; do echo "$i"; done ;;
  "image inspect "*) case " ${FAKE_HAVE-} " in *" $3 "*) exit 0 ;; *) exit 1 ;; esac ;;
  "compose up -d --no-build") exit "${FAKE_UP_RC-0}" ;;
  "compose restart "*) exit "${FAKE_RESTART_RC-0}" ;;
  *) exit 99 ;;
esac
FAKE
chmod +x "$tmp/bin/docker"
PATH="$tmp/bin:$PATH"
FAKE_CALLS="$tmp/calls"
export PATH FAKE_CALLS

pass=0
fail=0
check() { # 이름, 기대, 실제
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "ok   $1"
  else fail=$((fail + 1)); echo "FAIL $1: 기대 '$2', 실제 '$3'"; fi
}
run() { : > "$tmp/calls"; out=$(sh "$script" "$tmp/app" svc); rc=$?; }
called() { grep -c -- "$1" "$tmp/calls"; }

FAKE_IMAGES="a:1 b:2" FAKE_HAVE="a:1 b:2" run
check "이미지 다 있음 → 0" 0 "$rc"
check "  up은 --no-build로 한 번" 1 "$(called 'compose up -d --no-build')"
check "  restart 한 번" 1 "$(called 'compose restart svc')"
check "  빌드 명령 없음" 0 "$(grep -v -- '--no-build' "$tmp/calls" | grep -c build)"

FAKE_IMAGES="a:1 b:2" FAKE_HAVE="a:1" run
check "이미지 하나 없음 → 3" 3 "$rc"
check "  없는 이미지 이름을 알려 줌" "b:2" "$out"
check "  up·restart를 부르지 않음" 0 "$(called 'compose up\|compose restart')"

FAKE_DOWN=1 FAKE_IMAGES="a:1" run
check "docker 응답 없음 → 7(이미지 없음으로 보지 않음)" 7 "$rc"
check "  up을 부르지 않음" 0 "$(called 'compose up')"

FAKE_NOCONFIG=1 run
check "이미지 목록 못 읽음(옛 compose) → --no-build로 그냥 띄움" 0 "$rc"
check "  up 한 번" 1 "$(called 'compose up -d --no-build')"

FAKE_IMAGES="a:1" FAKE_HAVE="a:1" FAKE_UP_RC=1 run
check "up 실패 → 5" 5 "$rc"
check "  그래도 restart는 해 봄" 1 "$(called 'compose restart svc')"

FAKE_IMAGES="a:1" FAKE_HAVE="a:1" FAKE_RESTART_RC=1 run
check "restart 실패 → 6" 6 "$rc"

: > "$tmp/calls"; sh "$script" "$tmp/none" svc; check "폴더 없음 → 4" 4 "$?"
: > "$tmp/calls"; sh "$script" "$tmp/app"; check "서비스 이름 없음 → 4" 4 "$?"
check "  docker를 부르지 않음" 0 "$(wc -l < "$tmp/calls" | tr -d ' ')"

echo "통과 $pass, 실패 $fail"
[ "$fail" -eq 0 ]
