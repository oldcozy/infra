#!/bin/sh
# busy-count.sh 시험: 가짜 docker로 돌린다(실제 컨테이너는 건드리지 않는다).
#   돌리는 법: sh laptop/watchdog/tests/busy_count_test.sh      (Git Bash나 WSL. timeout·grep·tr만 있으면 된다)
# 가짜 docker는 FAKE_OPS(app.ops busy 출력 "backend=3 worker=-"), FAKE_SQL(psql 출력), FAKE_RUDA(루다 출력)로 답을 정한다.
set -u
here=$(cd "$(dirname "$0")" && pwd)
script="$here/../busy-count.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/ruda" "$tmp/sseobom"
cat > "$tmp/bin/docker" <<'FAKE'
#!/bin/sh
# docker compose exec -T <서비스> <명령...>
svc=$4
shift 4
case "$svc $*" in
  "backend python -c"*) [ -n "${FAKE_RUDA-}" ] && printf '%s\n' "$FAKE_RUDA"; [ -n "${FAKE_RUDA-}" ] ;;
  "backend python -m app.ops busy") [ -n "${FAKE_OPS_BACKEND-}" ] && printf '%s\n' "$FAKE_OPS_BACKEND"; [ -n "${FAKE_OPS_BACKEND-}" ] ;;
  "worker python -m app.ops busy") [ -n "${FAKE_OPS_WORKER-}" ] && printf '%s\n' "$FAKE_OPS_WORKER"; [ -n "${FAKE_OPS_WORKER-}" ] ;;
  "postgres "*) cat >/dev/null; [ -n "${FAKE_SQL-}" ] && printf '%s\n' "$FAKE_SQL"; [ -n "${FAKE_SQL-}" ] ;;
  *) exit 1 ;;
esac
FAKE
chmod +x "$tmp/bin/docker"
PATH="$tmp/bin:$PATH"
export PATH

pass=0
fail=0
check() { # 이름, 기대, 실제
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "ok   $1"
  else fail=$((fail + 1)); echo "FAIL $1: 기대 '$2', 실제 '$3'"; fi
}
run() { sh "$script" "$tmp/ruda" "$tmp/sseobom"; }

check "ops 숫자 줄 있음 → 그 숫자" "2 3" "$(FAKE_RUDA=2 FAKE_OPS_BACKEND=3 FAKE_SQL=9 run)"
check "ops 출력에 딴 줄이 섞여도 숫자 줄만" "0 4" "$(FAKE_RUDA=0 FAKE_OPS_BACKEND='warning: x
4' run)"
check "backend 실패 → worker 숫자" "1 5" "$(FAKE_RUDA=1 FAKE_OPS_WORKER=5 FAKE_SQL=9 run)"
check "ops 없음(옛 버전) → SQL 숫자" "0 7" "$(FAKE_RUDA=0 FAKE_OPS_BACKEND='No module named app.ops' FAKE_OPS_WORKER='No module named app.ops' FAKE_SQL=7 run)"
check "다 실패 → -1" "-1 -1" "$(run)"
check "루다만 실패" "-1 0" "$(FAKE_OPS_BACKEND=0 run)"
check "폴더 없음 → -1" "-1 -1" "$(FAKE_RUDA=1 FAKE_OPS_BACKEND=1 sh "$script" "$tmp/none1" "$tmp/none2")"
sh -n "$script" && check "sh -n" ok ok || check "sh -n" ok fail

echo "통과 $pass, 실패 $fail"
[ "$fail" = 0 ]
