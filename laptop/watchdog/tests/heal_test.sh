#!/bin/sh
# heal.sh·outbound-check.sh 시험: 가짜 docker·nsenter·curl·systemctl·pgrep으로 돌린다(실제 컨테이너·러너는 건드리지 않는다).
#   돌리는 법: sh laptop/watchdog/tests/heal_test.sh      (WSL이나 Linux. 끝 줄 "결과: 통과 N, 실패 0")
# 가짜 도구는 받은 명령을 $tmp/calls에 적고 $tmp/fake/ 안의 파일로 답을 정한다:
#   cf_<폴더이름>        그 앱 cloudflared 메트릭의 연결 수(없으면 메트릭을 못 읽음 → 로그로)
#   cflog_<폴더이름>     docker compose logs가 낼 글(없으면 빈 로그)
#   noctr_<폴더이름>     있으면 그 앱에 cloudflared 컨테이너가 없음
#   restart_rc           docker compose restart의 끝 코드(기본 0)
#   worker               pgrep이 찾을 글(이 글이 들어간 Runner.Worker가 돌고 있음)
#   pgrep_rc             있으면 pgrep이 이 끝 코드로 끝남(2 = pgrep 자체 실패)
#   curl_<번호>          outbound-check.sh에서 주소 끝이 /<번호>인 곳의 HTTP 코드(없으면 000)
set -u
here=$(cd "$(dirname "$0")" && pwd)
heal="$here/../heal.sh"
outb="$here/../outbound-check.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fake" "$tmp/state" "$tmp/apps/ruda" "$tmp/apps/app" "$tmp/apps/my-gpt" "$tmp/runners"
FAKE="$tmp/fake"
CALLS="$tmp/calls"
export FAKE CALLS

cat > "$tmp/bin/docker" <<'EOF'
#!/bin/sh
echo "docker $* @$(basename "$PWD")" >> "$CALLS"
app=$(basename "$PWD")
case "$*" in
  "compose ps -q cloudflared") [ -f "$FAKE/noctr_$app" ] || echo "cid-$app" ;;
  "inspect -f {{.State.Pid}} cid-"*) echo "4${#3}" ;;
  "compose logs --no-color --since "*" cloudflared") [ -f "$FAKE/cflog_$app" ] && cat "$FAKE/cflog_$app"; exit 0 ;;
  "compose restart cloudflared") [ -f "$FAKE/restart_hang" ] && sleep 10; exit "$(cat "$FAKE/restart_rc" 2>/dev/null || echo 0)" ;;
  *) exit 99 ;;
esac
EOF
# 가짜 nsenter: inspect가 낸 PID로 어느 앱인지 알 수 없으니 마지막으로 docker를 부른 폴더를 쓴다
cat > "$tmp/bin/nsenter" <<'EOF'
#!/bin/sh
echo "nsenter $*" >> "$CALLS"
app=$(tail -n 1 "$CALLS.lastapp" 2>/dev/null)
url=; for a in "$@"; do url=$a; done
case $url in *:20241/metrics) ;; *) exit 7 ;; esac
[ -f "$FAKE/cf_$app" ] || exit 7
echo "# HELP cloudflared_tunnel_ha_connections Number of active ha connections"
echo "cloudflared_tunnel_ha_connections $(cat "$FAKE/cf_$app")"
EOF
cat > "$tmp/bin/systemctl" <<'EOF'
#!/bin/sh
echo "systemctl $*" >> "$CALLS"
exit 0
EOF
cat > "$tmp/bin/pgrep" <<'EOF'
#!/bin/sh
echo "pgrep $*" >> "$CALLS"
[ -f "$FAKE/pgrep_rc" ] && exit "$(cat "$FAKE/pgrep_rc")"
[ -f "$FAKE/worker" ] || exit 1
pat=; for a in "$@"; do pat=$a; done
case "$(cat "$FAKE/worker")" in *"$pat"*) echo 123; exit 0 ;; esac
exit 1
EOF
cat > "$tmp/bin/curl" <<'EOF'
#!/bin/sh
url=; for a in "$@"; do url=$a; done
echo "curl $*" >> "$CALLS"
n=${url##*/}
if [ -f "$FAKE/curl_$n" ]; then printf '%s' "$(cat "$FAKE/curl_$n")"; exit 0; fi
printf '000'; exit 28
EOF
chmod +x "$tmp/bin/"*
# 가짜 docker가 부른 폴더를 nsenter가 알게: docker를 감싸 마지막 폴더를 적는다
mv "$tmp/bin/docker" "$tmp/bin/docker.real"
cat > "$tmp/bin/docker" <<'EOF'
#!/bin/sh
[ "$1" = compose ] && basename "$PWD" >> "$CALLS.lastapp"
exec "$(dirname "$0")/docker.real" "$@"
EOF
chmod +x "$tmp/bin/docker"
PATH="$tmp/bin:$PATH"
export PATH

pass=0
fail=0
check() { # 이름, 기대, 실제
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "ok   $1"
  else fail=$((fail + 1)); echo "FAIL $1: 기대 '$2', 실제 '$3'"; fi
}
has() { case $2 in *"$1"*) echo yes ;; *) echo no ;; esac; }
called() { n=$(grep -c -- "$1" "$CALLS" 2>/dev/null); echo "${n:-0}"; }
metric() { printf '%s\n' "$out" | awk -v k="$1" '$1 == k { print $2 }'; }

T=1700000000
GH=1 CF=1 DEP=0 CFON=1 RNON=1
# 한 회차(1분). 앱 셋, 러너 넷
run() {
  out=$(HEAL_STATE_DIR="$tmp/state" HEAL_NOW=$T sh "$heal" "$GH" "$CF" "$DEP" "$CFON" "$RNON" "$tmp/runners" "infra,ruda,sseobom,mygpt" \
    "$tmp/apps/ruda" "$tmp/apps/app" "$tmp/apps/my-gpt")
  T=$((T + 60))
}
reset() { rm -rf "$tmp/state" "${FAKE:?}"/* "$CALLS" "$CALLS.lastapp" "$tmp/runners"; mkdir -p "$tmp/state" "$tmp/runners"; T=1700000000; GH=1 CF=1 DEP=0 CFON=1 RNON=1; }

# ---- 1. 모두 정상(메트릭 연결 4개) ----
reset
echo 4 > "$FAKE/cf_ruda"; echo 4 > "$FAKE/cf_app"; echo 4 > "$FAKE/cf_my-gpt"
run
check "1. 정상: 끝에 END" END "$(printf '%s\n' "$out" | tail -n 1)"
check "1. 연결 수(메트릭)" 4 "$(metric 'laptop_cloudflared_connections{app="ruda"}')"
check "1. 붙음" 1 "$(metric 'laptop_cloudflared_ok{app="sseobom"}')"
check "1. 다시 켠 횟수 0" 0 "$(metric 'laptop_watchdog_cloudflared_restarts_total{app="mygpt"}')"
check "1. 로그 없음" no "$(has 'LOG ' "$out")"
check "1. restart 안 부름" 0 "$(called 'restart')"
check "1. HELP 줄은 지표마다 한 번" 1 "$(printf '%s\n' "$out" | grep -c '^# HELP laptop_cloudflared_ok ')"

# ---- 2. 루다 cloudflared만 연결 0: 3분 넘게 → 루다만 restart ----
reset
echo 0 > "$FAKE/cf_ruda"; echo 4 > "$FAKE/cf_app"; echo 4 > "$FAKE/cf_my-gpt"
run; run; run
check "2. 3회차(2분)까지는 안 켬" 0 "$(called 'compose restart cloudflared')"
check "2.   안 붙음으로 보임" 0 "$(metric 'laptop_cloudflared_ok{app="ruda"}')"
run
check "2. 4회차(3분)에 켬" 1 "$(called 'compose restart cloudflared')"
check "2.   루다 폴더에서" 1 "$(called 'compose restart cloudflared @ruda')"
check "2.   로그 한 줄" yes "$(has 'LOG ruda cloudflared가 Cloudflare에 3분 넘게 못 붙음(연결 0개, 메트릭, WSL 바깥 연결은 정상) → cloudflared만 다시 켬' "$out")"
check "2.   횟수 1" 1 "$(metric 'laptop_watchdog_cloudflared_restarts_total{app="ruda"}')"
check "2.   써봄은 그대로" 0 "$(metric 'laptop_watchdog_cloudflared_restarts_total{app="sseobom"}')"
# 계속 0이면 다시 3분 뒤 한 번 더, 그다음은 30분 안에 더 안 함(로그 한 줄)
run; run; run; run
check "2. 두 번째(3분 뒤)" 2 "$(called 'compose restart cloudflared')"
i=0; while [ $i -lt 20 ]; do run; i=$((i + 1)); done
check "2. 30분 안에 2번까지만" 2 "$(called 'compose restart cloudflared')"
check "2.   그만둔다는 표시" yes "$([ -f "$tmp/state/cf_ruda.held" ] && echo yes || echo no)"
# 30분이 지나면(첫 번째에서 30분) 다시 할 수 있다
i=0; while [ $i -lt 6 ]; do run; i=$((i + 1)); done
check "2. 첫 번째에서 30분 지나면 다시" 3 "$(called 'compose restart cloudflared')"

# ---- 2-1. 다시 켜는 중에 heal.sh가 끊겨도(watchdog의 timeout) 30분 2번 한도는 지킨다 ----
reset
echo 0 > "$FAKE/cf_ruda"; touch "$FAKE/restart_hang"
hung() { timeout 2 env HEAL_STATE_DIR="$tmp/state" HEAL_NOW=$T sh "$heal" 1 1 0 1 1 - "" "$tmp/apps/ruda" - - >/dev/null 2>&1; T=$((T + 60)); }
run; run; run
i=0; while [ $i -lt 12 ]; do hung; i=$((i + 1)); done
check "2-1. 끊겨도 30분에 2번까지만" 2 "$(called 'compose restart cloudflared')"
check "2-1.   누적 횟수도 남음" 2 "$(cat "$tmp/state/cf_ruda.total")"

# ---- 3. 그만둔다는 로그는 한 번만 ----
reset
echo 0 > "$FAKE/cf_ruda"
HEAL_MAX_TIMES=0 && export HEAL_MAX_TIMES
logs=0
i=0; while [ $i -lt 8 ]; do run; case $out in *"더 하지 않음"*) logs=$((logs + 1)) ;; esac; i=$((i + 1)); done
unset HEAL_MAX_TIMES
check "3. 횟수 다 씀 → restart 없음" 0 "$(called 'compose restart cloudflared')"
check "3.   로그는 한 번" 1 "$logs"
echo 3 > "$FAKE/cf_ruda"; run
check "3. 다시 붙으면 로그" yes "$(has 'LOG ruda cloudflared 다시 붙음' "$out")"

# ---- 4. WSL 바깥이 막힘(cf=0) → 세지 않음, 풀린 뒤 3분 다시 셈 ----
reset
echo 0 > "$FAKE/cf_ruda"
CF=0; i=0; while [ $i -lt 6 ]; do run; i=$((i + 1)); done
check "4. WSL 바깥이 막힌 동안 안 켬" 0 "$(called 'compose restart cloudflared')"
CF=1; run; run; run
check "4. 풀린 뒤 3회차까지 안 켬" 0 "$(called 'compose restart cloudflared')"
run
check "4. 풀린 뒤 3분에 켬" 1 "$(called 'compose restart cloudflared')"

# ---- 5. 배포 표시·설정으로 꺼 둠 ----
reset
echo 0 > "$FAKE/cf_ruda"
DEP=1; i=0; while [ $i -lt 6 ]; do run; i=$((i + 1)); done
check "5. 배포 표시 → 안 켬" 0 "$(called 'compose restart cloudflared')"
DEP=0; CFON=0; logs=0; i=0; while [ $i -lt 6 ]; do run; case $out in *"설정으로 꺼 둠"*) logs=$((logs + 1)) ;; esac; i=$((i + 1)); done
check "5. HEAL_CLOUDFLARED=0 → 안 켬" 0 "$(called 'compose restart cloudflared')"
check "5.   로그(설정으로 꺼 둠) 한 번" 1 "$logs"

# ---- 6. 한동안 안 불림(멈춤 표시 등) → 이어지던 시각을 버림 ----
reset
echo 0 > "$FAKE/cf_ruda"
run; run; run
T=$((T + 600))
run
check "6. 10분 쉬었다 오면 처음부터" 0 "$(called 'compose restart cloudflared')"
run; run
check "6.   3분 안 지남" 0 "$(called 'compose restart cloudflared')"
run
check "6.   3분 지나면 켬" 1 "$(called 'compose restart cloudflared')"

# ---- 7. 메트릭을 못 읽음 → 로그로 ----
reset
printf '%s\n' "cloudflared-1  | 2026-12-12T01:40:00Z INF Registered tunnel connection connIndex=0" \
  "cloudflared-1  | 2026-12-12T01:44:58Z ERR Failed to dial to edge with quic: timeout" > "$FAKE/cflog_ruda"
printf '%s\n' "cloudflared-1  | 2026-12-12T01:44:58Z ERR Failed to dial to edge" \
  "cloudflared-1  | 2026-12-12T01:45:30Z INF Registered tunnel connection connIndex=1" > "$FAKE/cflog_app"
run
check "7. 로그: 마지막 등록 뒤 ERR → 안 붙음" 0 "$(metric 'laptop_cloudflared_ok{app="ruda"}')"
check "7.   연결 수는 모름" -1 "$(metric 'laptop_cloudflared_connections{app="ruda"}')"
check "7. 로그: ERR 뒤 다시 등록 → 붙음" 1 "$(metric 'laptop_cloudflared_ok{app="sseobom"}')"
check "7. 로그가 조용함 → 붙음" 1 "$(metric 'laptop_cloudflared_ok{app="mygpt"}')"
run; run; run
check "7. 로그로도 3분 넘으면 켬" yes "$(has '못 붙음(로그에 연결 오류만' "$out")"
check "7.   루다만" 1 "$(called 'compose restart cloudflared @ruda')"
check "7.   compose 파일은 안 바꿈(up·build 없음)" 0 "$(called 'compose up')"

# ---- 7-1. 로그 방식은 edge·터널 연결 오류만 센다(앱 쪽 오류는 뺀다. 12-12 검토) ----
reset
printf '%s\n' "cloudflared-1  | 2026-12-12T01:40:00Z INF Registered tunnel connection connIndex=0" \
  "cloudflared-1  | 2026-12-12T01:44:58Z ERR Unable to reach the origin service. The service may be down error=\"dial tcp 172.18.0.3:8100: connect: connection refused\" originService=http://app:8100" \
  "cloudflared-1  | 2026-12-12T01:44:58Z ERR Request failed error=\"Unable to reach the origin service\" connIndex=0" \
  "cloudflared-1  | 2026-12-12T01:44:59Z ERR some other error" > "$FAKE/cflog_ruda"
printf '%s\n' "cloudflared-1  | 2026-12-12T01:40:00Z INF Registered tunnel connection connIndex=0" \
  "cloudflared-1  | 2026-12-12T01:44:58Z ERR Serve tunnel error error=\"timeout: no recent network activity\" connIndex=0" > "$FAKE/cflog_app"
printf '%s\n' "cloudflared-1  | 2026-12-12T01:44:58Z ERR Unable to establish connection with Cloudflare edge error=\"DialContext error\"" \
  "cloudflared-1  | 2026-12-12T01:44:59Z INF Retrying connection in up to 2s connIndex=0" > "$FAKE/cflog_my-gpt"
run
check "7-1. 앱 쪽 오류(origin·Request failed)·다른 ERR → 붙음" 1 "$(metric 'laptop_cloudflared_ok{app="ruda"}')"
check "7-1. Serve tunnel error → 안 붙음" 0 "$(metric 'laptop_cloudflared_ok{app="sseobom"}')"
check "7-1. Unable to establish connection → 안 붙음" 0 "$(metric 'laptop_cloudflared_ok{app="mygpt"}')"
run; run; run
check "7-1. 앱 쪽 오류만 있는 루다는 안 켬" 0 "$(called 'compose restart cloudflared @ruda')"
check "7-1. 연결 오류인 써봄은 켬" 1 "$(called 'compose restart cloudflared @app')"

# ---- 8. 컨테이너 없음·앱 폴더 없음 ----
reset
touch "$FAKE/noctr_ruda"
rmdir "$tmp/apps/my-gpt"
run
check "8. cloudflared 컨테이너 없음 → 모름" -1 "$(metric 'laptop_cloudflared_ok{app="ruda"}')"
check "8. 폴더 없는 앱은 지표도 없음" "" "$(metric 'laptop_cloudflared_ok{app="mygpt"}')"
mkdir -p "$tmp/apps/my-gpt"

# ---- 9. 러너 ----
reset
rlog() { # 이름, 줄들(분 단위 오프셋:종류)  — 지금(T) 기준으로 시각을 만든다
  name=$1; shift
  mkdir -p "$tmp/runners/$name/_diag"
  echo "actions.runner.oldcozy-$name.$name-laptop.service" > "$tmp/runners/$name/.service"
  : > "$tmp/runners/$name/_diag/Runner_20261212-000000-utc.log"
  for e in "$@"; do
    off=${e%%:*}; kind=${e#*:}
    ts=$(date -u -d "@$((T - off * 60))" '+%Y-%m-%d %H:%M:%S')
    case $kind in
      ERR) echo "[${ts}Z ERR  RunnerServer] System.TimeoutException: The operation was canceled." ;;
      INFO) echo "[${ts}Z INFO MessageListener] Sleeping for 30 seconds before retrying." ;;
      OK) echo "[${ts}Z INFO Terminal] WRITE LINE: ${ts}Z: Runner reconnected." ;;
    esac >> "$tmp/runners/$name/_diag/Runner_20261212-000000-utc.log"
  done
}
for n in infra ruda sseobom mygpt; do rlog "$n" "30:INFO"; done
rlog ruda 7:ERR 7:INFO 5:ERR 5:INFO 3:ERR 1:ERR 0:INFO
run
check "9. 러너 ERR 6분째(지금도) → ruda만 다시 켬" 1 "$(called 'systemctl restart actions.runner.oldcozy-ruda.ruda-laptop.service')"
check "9.   systemctl은 한 번" 1 "$(called 'systemctl')"
check "9.   로그" yes "$(has 'LOG 러너 ruda이 GitHub에 6분 넘게 못 붙음' "$out")"
check "9.   지표 ok 0" 0 "$(metric 'laptop_runner_ok{runner="ruda"}')"
check "9.   다른 러너 ok 1" 1 "$(metric 'laptop_runner_ok{runner="infra"}')"
check "9.   횟수" 1 "$(metric 'laptop_watchdog_runner_restarts_total{runner="ruda"}')"

reset
for n in infra ruda sseobom mygpt; do rlog "$n" "30:INFO"; done
rlog sseobom 4:ERR 2:ERR 0:ERR
run
check "9. ERR 4분째 → 안 켬" 0 "$(called 'systemctl')"
reset
rlog infra 20:ERR 15:ERR 12:ERR 9:INFO
run
check "9. ERR가 끝난 지 오래(9분 전 뒤로 없음) → 안 켬" 0 "$(called 'systemctl')"
check "9.   ok 1" 1 "$(metric 'laptop_runner_ok{runner="infra"}')"
reset
rlog infra 9:ERR 7:ERR 5:OK 4:ERR 2:ERR 0:ERR
run
check "9. 다시 붙은 줄 뒤로 4분 → 안 켬" 0 "$(called 'systemctl')"

reset
rlog mygpt 8:ERR 6:ERR 4:ERR 2:ERR 0:ERR
echo "$tmp/runners/mygpt/bin/Runner.Worker" > "$FAKE/worker"
run
check "9. 작업 중(Runner.Worker) → 안 건드림" 0 "$(called 'systemctl')"
check "9.   로그(작업 중)" yes "$(has '작업을 돌리는 중' "$out")"
check "9.   busy 1" 1 "$(metric 'laptop_runner_busy{runner="mygpt"}')"
rm -f "$FAKE/worker"
# pgrep이 실패(끝 코드 2)하면 작업 중인지 모름 → 건드리지 않는다
echo 2 > "$FAKE/pgrep_rc"; run
check "9. pgrep 실패 → 안 건드림" "0 1" "$(called 'systemctl') $(metric 'laptop_runner_busy{runner="mygpt"}')"
rm -f "$FAKE/pgrep_rc"
# 경로가 다르게 보이는 Runner.Worker(링크 등): 경로 없이 한 번 더 찾아 건드리지 않는다
echo "/srv/other-path/bin/Runner.Worker" > "$FAKE/worker"; run
check "9. 경로 없이 찾은 Runner.Worker → 안 건드림" 0 "$(called 'systemctl')"
check "9.   경로 없이 한 번 더 찾음" yes "$(grep -q '^pgrep -f Runner.Worker$' "$CALLS" && echo yes || echo no)"
rm -f "$FAKE/worker"
# pgrep이 없으면 → 건드리지 않는다(PATH에서 가짜 pgrep을 숨기고, 진짜 pgrep도 안 보이게 sh 등만 있는 폴더로)
mkdir -p "$tmp/nopgrep"
for t in sh awk cat date head ls tr grep mkdir rm mv timeout docker docker.real nsenter systemctl curl basename dirname tail; do
  w=$(command -v "$t" 2>/dev/null) && ln -sf "$w" "$tmp/nopgrep/$t"
done
out=$(PATH="$tmp/nopgrep" HEAL_STATE_DIR="$tmp/state" HEAL_NOW=$T "$tmp/nopgrep/sh" "$heal" 1 1 0 1 1 "$tmp/runners" mygpt - - -)
T=$((T + 60))
check "9. pgrep 없음 → 안 건드림" "0 1" "$(called 'systemctl') $(metric 'laptop_runner_busy{runner="mygpt"}')"
GH=0; run
check "9. WSL→GitHub이 안 닿음 → 안 건드림(로그도 없음)" "0 no" "$(called 'systemctl') $(has 'LOG 러너' "$out")"
GH=1; DEP=1; run
check "9. 배포 표시 → 안 건드림" 0 "$(called 'systemctl')"
DEP=0; RNON=0; run
check "9. HEAL_RUNNER=0 → 안 건드림" 0 "$(called 'systemctl')"
RNON=1
i=0; while [ $i -lt 6 ]; do rlog mygpt 8:ERR 6:ERR 4:ERR 2:ERR 0:ERR; run; i=$((i + 1)); done
check "9. 30분에 2번까지만" 2 "$(called 'systemctl restart')"

reset
rlog infra 8:ERR 6:ERR 4:ERR 2:ERR 0:ERR
rm -f "$tmp/runners/infra/.service"
run
check "9. 서비스 이름을 모르면 안 켬" 0 "$(called 'systemctl')"
check "9.   로그" yes "$(has '서비스 이름을 모름' "$out")"
rm -rf "$tmp/runners/infra"
run
check "9. 러너 폴더 없음 → 지표 없음" "" "$(metric 'laptop_runner_ok{runner="infra"}')"

# ---- 10. 출력 형식: 지표 줄은 모두 '이름{라벨} 값', !·% 없음(cmd가 읽음) ----
reset
echo 0 > "$FAKE/cf_ruda"; rlog ruda 8:ERR 6:ERR 4:ERR 2:ERR 0:ERR
run; run; run; run
bad=$(printf '%s\n' "$out" | grep -v -e '^LOG ' -e '^# HELP ' -e '^# TYPE ' -e '^END$' | grep -c -v -E '^[a-z_]+\{[a-z]+="[a-z]+"\} -?[0-9]+$')
check "10. 지표 줄 형식" 0 "$bad"
check "10. ! % 없음" 0 "$(printf '%s\n' "$out" | grep -c '[!%]')"

# ---- 11. outbound-check.sh ----
: > "$CALLS"
echo 200 > "$FAKE/curl_1"; echo 421 > "$FAKE/curl_2"
o=$(sh "$outb" 3 5 "https://x/1" "https://x/2" "https://x/3")
check "11. 주소마다 코드, 못 닿으면 000" "200 421 000" "$o"
check "11. IPv4로(-4)" 3 "$(called 'curl -4 ')"
check "11. 시간 제한을 넘김" 3 "$(called '--connect-timeout 3 -m 5')"
o=$(sh "$outb" 3 5)
check "11. 주소 없음 → 빈 줄" "" "$o"
echo xx > "$FAKE/curl_1"
check "11. 이상한 답은 000" "000" "$(sh "$outb" 3 5 "https://x/1")"
# 스스로 못 잼(임시 폴더를 못 만듦) → 아무것도 내지 않음(000을 내면 watchdog이 WSL 바깥 꼬임으로 셀 수 있음. 12-12 검토)
check "11. mktemp 실패 → 빈 출력" "" "$(TMPDIR="$tmp/없는폴더" sh "$outb" 3 5 "https://x/1" "https://x/2" "https://x/3")"
check "11. curl이 없음 → 빈 출력" "" "$(PATH="$tmp/빈폴더" "$tmp/nopgrep/sh" "$outb" 3 5 "https://x/1")"

# ---- 12. 안쪽 시간 제한은 watchdog의 HEAL_MAX_SEC(35초)보다 짧다(끊기기 전에 끝나고 횟수가 남게. 12-12 검토) ----
big=$(grep -o 'timeout [0-9][0-9]*' "$heal" | awk '$2 >= 35' | wc -l)
check "12. heal.sh 안 timeout은 모두 35초보다 짧음" 0 "$big"
check "12. config.cmd HEAL_MAX_SEC=35" 1 "$(grep -c 'set "HEAL_MAX_SEC=35"' "$here/../../config.cmd")"

echo "결과: 통과 $pass, 실패 $fail"
[ "$fail" -eq 0 ]
