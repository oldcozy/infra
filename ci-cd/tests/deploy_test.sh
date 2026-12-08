#!/bin/sh
# shellcheck disable=SC2089,SC2090 # SETUP_CMD·PRE_CMD는 deploy.sh가 sh -c로 돌리는 명령 글자(따옴표째로 넘기는 것이 맞다)
# deploy.sh 시험: 가짜 앱 저장소(원격 bare + 운영 clone)로 docker·Windows 없이 돌려 본다.
#   (WSL 또는 리눅스) sh ci-cd/tests/deploy_test.sh
# 연결기 재시작(schtasks.exe 등)은 실제 Windows 작업을 건드리므로 DRY_RUN으로만 본다.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
DEPLOY="$HERE/deploy.sh"
T=$(mktemp -d)
trap 'kill "$HTTP_PID" 2>/dev/null; rm -rf "$T"' EXIT
# 배포 기록(그라파나 .prom)은 시험 폴더에(이 PC·노트북의 C:\ProgramData\infra-metrics를 건드리지 않게). 40에서 따로 본다
export DEPLOY_METRICS_DIR="$T/dm"; mkdir -p "$DEPLOY_METRICS_DIR"
PASS=0; FAILN=0
ok()  { PASS=$((PASS + 1)); echo "  ✓ $*"; }
bad() { FAILN=$((FAILN + 1)); echo "  ✗ $*"; }

# 가짜 health 서버
mkdir -p "$T/www/api"; echo '{"ok": true}' > "$T/www/api/health"; echo login > "$T/www/login"
PORT=$((20000 + $$ % 20000))
(cd "$T/www" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1) &
HTTP_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null "http://127.0.0.1:$PORT/login" && break; sleep 0.3; done

git config --global init.defaultBranch >/dev/null 2>&1 || true
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
git init -q --bare -b main "$T/origin.git"
git clone -q "$T/origin.git" "$T/dev" 2>/dev/null
cd "$T/dev" || exit 2
printf '* text=auto eol=lf\n*.cmd text eol=crlf\n' > .gitattributes
mkdir -p backend scripts/server docs
echo 'v1' > backend/app.py
echo 'agent v1' > scripts/agent.py
printf '@echo off\necho hi\n' > scripts/server/run_agent.cmd
git add -A && git commit -qm init && git push -q origin main
git clone -q "$T/origin.git" "$T/prod"

commit() { # commit <파일> <내용>
  (cd "$T/dev" && mkdir -p "$(dirname "$1")" && echo "$2" > "$1" && git add -A && git commit -qm "$1" && git push -q origin main)
  (cd "$T/dev" && git rev-parse HEAD)
}

base_env() {
  export APP_NAME=fake APP_DIR="$T/prod" DEPLOY_BRANCH=main
  export SETUP_CMD="echo setup-ran >> $T/setup.log"
  export SETUP_SKIP_REGEX='^(docs/|.*\.md$)'
  export HEALTH_URLS="http://127.0.0.1:$PORT/api/health|true http://127.0.0.1:$PORT/login"
  export HEALTH_TIMEOUT_SEC=3
  export AGENT_PATHS_REGEX='^scripts/[^/]+\.py$|^scripts/server/run_agent\.cmd$'
  export AGENT_TASK='fake 연결기' AGENT_CMDLINE='scripts\agent.py serve'
  export LOCK_FILE="$T/deploy.lock"
  # 배포 중 표시는 시험 폴더에(이 PC의 C:\ProgramData를 건드리지 않게)
  export DEPLOY_FLAG="$T/flagdir/deploying" DEPLOY_FLAG_TOUCH_SEC=1
  unset DEPLOY_REF BUSY_CMD BUSY_APP BUSY_COUNT_SH FORCE NO_WAIT DRY_RUN WIN_HEALTH_URLS WIN_HEALTH_RESTART WAIT_MAX_MIN WAIT_INTERVAL_SEC GITHUB_STEP_SUMMARY
  unset SETUP_PATHS_REGEX PRE_CMD PRE_PATHS_REGEX NO_PRE WIN_HEALTH_HOST_ENV AGENT_PIDFILE AGENT_RESTART AGENT_RESPAWN_WAIT_SEC AGENT_START_WAIT_SEC AGENT_POLL_SEC
  # 디스크 여유는 시험 폴더만(이 PC의 C·D 여유에 따라 결과가 달라지지 않게). 33·34에서 따로 본다
  export DISK_MIN_FREE_GB="$T:0"
  unset FIRST_FULL
}
head_prod() { git -C "$T/prod" rev-parse HEAD; }
# 마지막으로 성공한 배포 기록(없으면 빈 값)
ok_ref() { git -C "$T/prod" rev-parse --verify -q 'refs/infra-deploy/last-ok^{commit}' 2>/dev/null || true; }
runs() { [ -f "$T/setup.log" ] && grep -c . "$T/setup.log" || echo 0; }

echo "1. dry-run: 새 커밋이 있어도 아무것도 안 바꿈"
base_env; c1=$(commit backend/app.py v2); before=$(head_prod)
DRY_RUN=1 DEPLOY_REF=$c1 sh "$DEPLOY" > "$T/out1" 2>&1; rc=$?
[ $rc -eq 0 ] && ok "exit 0" || { bad "exit $rc"; cat "$T/out1"; }
[ "$(head_prod)" = "$before" ] && ok "HEAD 그대로" || bad "HEAD가 바뀜"
[ "$(runs)" = 0 ] && ok "setup 안 돌림" || bad "setup이 돌았음"
grep -q '(dry-run) sh -c' "$T/out1" && ok "할 일 출력" || bad "dry-run 출력 없음"

echo "2. 실제: 백엔드 변경 → 받기·setup·health OK, 연결기 안 건드림"
base_env; GITHUB_STEP_SUMMARY="$T/summary.md" DEPLOY_REF=$c1 sh "$DEPLOY" > "$T/out2" 2>&1; rc=$?
[ $rc -eq 0 ] && ok "exit 0" || { bad "exit $rc"; cat "$T/out2"; }
[ "$(head_prod)" = "$c1" ] && ok "HEAD = CI 통과 커밋" || bad "HEAD가 다름"
[ "$(runs)" = 1 ] && ok "setup 1번" || bad "setup 횟수 $(runs)"
[ "$(ok_ref)" = "$c1" ] && ok "성공 기록(refs/infra-deploy/last-ok) = 받은 커밋" || bad "성공 기록이 다름: $(ok_ref)"
grep -q '연결기: 안 함' "$T/out2" && ok "연결기 안 건드림" || bad "연결기 표시 이상"
grep -q 'health: OK' "$T/summary.md" && ok "GITHUB_STEP_SUMMARY 씀" || bad "요약 없음"

echo "3. 같은 커밋 다시 → 아무것도 안 함"
base_env; DEPLOY_REF=$c1 sh "$DEPLOY" > "$T/out3" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(runs)" = 1 ] && ok "exit 0, setup 안 함" || { bad "rc=$rc runs=$(runs)"; cat "$T/out3"; }

echo "4. 문서만 바뀜 → 받기는 하고 빌드 건너뜀"
base_env; c2=$(commit docs/readme.md doc)
DEPLOY_REF=$c2 sh "$DEPLOY" > "$T/out4" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c2" ] && [ "$(runs)" = 1 ] && ok "받음, 빌드 건너뜀" || { bad "rc=$rc runs=$(runs)"; cat "$T/out4"; }

echo "5. DEPLOY_REF가 main 끝보다 뒤(옛 커밋) → 새 것까지 받지 않음"
base_env; c3=$(commit backend/app.py v3); c4=$(commit backend/app.py v4)
DEPLOY_REF=$c3 sh "$DEPLOY" > "$T/out5" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c3" ] && ok "c3까지만 받음(c4는 CI 뒤 따로)" || { bad "rc=$rc"; cat "$T/out5"; }

echo "6. 진행 중 작업 1개 → 0개가 될 때까지 기다림(기다리는 동안은 배포 중 표시 없음)"
base_env; echo 2 > "$T/busy"; rm -f "$T/flag_while_wait"
export BUSY_CMD="[ -f '$DEPLOY_FLAG' ] && echo yes >> $T/flag_while_wait; n=\$(cat $T/busy); echo \$n; [ \$n -gt 0 ] && echo \$((n-1)) > $T/busy; true" WAIT_INTERVAL_SEC=1
DEPLOY_REF=$c4 sh "$DEPLOY" > "$T/out6" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(grep -c '진행 중 작업 [0-9]*개 → 기다려요' "$T/out6")" = 2 ] && [ "$(head_prod)" = "$c4" ] \
  && ok "두 번 기다린 뒤 배포" || { bad "rc=$rc"; cat "$T/out6"; }
[ ! -f "$T/flag_while_wait" ] && ok "기다리는 동안 표시 없음" || bad "기다리는 동안 표시가 있었음"

echo "7. 진행 중 작업이 안 끝남(WAIT_MAX_MIN=0) → 배포 안 하고 실패"
base_env; c5=$(commit backend/app.py v5); before=$(head_prod); n0=$(runs)
BUSY_CMD='echo 1' WAIT_MAX_MIN=0 DEPLOY_REF=$c5 sh "$DEPLOY" > "$T/out7" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$before" ] && [ "$(runs)" = "$n0" ] && ok "exit $rc, 안 받음" || { bad "rc=$rc"; cat "$T/out7"; }

echo "8. 진행 중 작업 수를 못 읽음 → 경고하고 진행"
base_env; BUSY_CMD='echo oops; exit 3' DEPLOY_REF=$c5 sh "$DEPLOY" > "$T/out8" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '::warning::진행 중 작업 수를 못 읽었어요' "$T/out8" && ok "경고 후 배포" || { bad "rc=$rc"; cat "$T/out8"; }

echo "9. 작업 트리가 더러움 → 아무것도 안 하고 실패"
base_env; c6=$(commit backend/app.py v6); echo local >> "$T/prod/backend/app.py"; before=$(head_prod)
DEPLOY_REF=$c6 sh "$DEPLOY" > "$T/out9" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$before" ] && grep -q '커밋 안 된 변경' "$T/out9" && ok "exit $rc" || { bad "rc=$rc"; cat "$T/out9"; }
git -C "$T/prod" checkout -q -- backend/app.py

echo "10. health 실패 → 실패로 끝남"
base_env; HEALTH_URLS="http://127.0.0.1:$PORT/api/health|nope" DEPLOY_REF=$c6 sh "$DEPLOY" > "$T/out10" 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q '::error::health 확인 실패' "$T/out10" && ok "exit $rc" || { bad "rc=$rc"; cat "$T/out10"; }
grep -q '배포 중 표시 만듦' "$T/out10" && [ ! -e "$DEPLOY_FLAG" ] && ok "실패해도 배포 중 표시 지움" || bad "표시가 남았거나 안 만들어짐"

echo "11. 연결기 코드(.py, .cmd) 변경 → 연결기 재시작 계획(dry-run), .cmd는 CRLF로 받고 작업 트리 깨끗"
base_env; commit scripts/agent.py 'agent v2' >/dev/null; (cd "$T/dev" && printf '@echo off\necho v2\n' > scripts/server/run_agent.cmd && git commit -qam cmd && git push -q origin main); c8=$(git -C "$T/dev" rev-parse HEAD)
DRY_RUN=1 DEPLOY_REF=$c8 sh "$DEPLOY" > "$T/out11a" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q 'schtasks.exe /End /TN "fake 연결기"' "$T/out11a" && ok "재시작 계획 출력" || { bad "rc=$rc"; cat "$T/out11a"; }
AGENT_PATHS_REGEX='^nothing$' DEPLOY_REF=$c8 sh "$DEPLOY" > "$T/out11b" 2>&1; rc=$?
if [ $rc -eq 0 ] && od -c "$T/prod/scripts/server/run_agent.cmd" | grep -q '\\r' && [ -z "$(git -C "$T/prod" status --porcelain)" ]; then
  ok ".cmd CRLF, 작업 트리 깨끗"
else bad "rc=$rc"; cat "$T/out11b"; git -C "$T/prod" status --short; fi

echo "12. 설정 파일로 받기(환경 변수가 먼저)"
base_env; c9=$(commit backend/app.py v9)
cat > "$T/app.conf" <<EOF
# 주석
APP_NAME="from-file"
SETUP_CMD='echo setup-ran >> $T/setup.log'
EOF
unset SETUP_CMD
DEPLOY_REF=$c9 sh "$DEPLOY" "$T/app.conf" > "$T/out12" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '== fake 배포 시작' "$T/out12" && [ "$(head_prod)" = "$c9" ] && ok "파일 값 + 환경 변수 우선" || { bad "rc=$rc"; cat "$T/out12"; }

echo "13. 필수 설정 빠짐 → exit 2"
base_env; unset HEALTH_URLS; sh "$DEPLOY" > "$T/out13" 2>&1; rc=$?
[ $rc -eq 2 ] && grep -q 'HEALTH_URLS' "$T/out13" && ok "exit 2" || { bad "rc=$rc"; cat "$T/out13"; }

echo "14. 다른 앱 배포가 잠금을 쥠 → 기다렸다가 진행"
base_env; c10=$(commit backend/app.py v10)
( flock 9; sleep 3 ) 9>>"$LOCK_FILE" &
sleep 0.5
DEPLOY_REF=$c10 sh "$DEPLOY" > "$T/out14" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '다른 앱 배포가 진행 중' "$T/out14" && [ "$(head_prod)" = "$c10" ] && ok "기다린 뒤 배포" || { bad "rc=$rc"; cat "$T/out14"; }

echo "15. 배포 중 표시: 받기~빌드 동안 있고(앱 이름·시각), 끝나면 지움"
base_env; c11=$(commit backend/app.py v11); rm -f "$T/flag_seen"
export SETUP_CMD="cat '$DEPLOY_FLAG' > $T/flag_seen 2>/dev/null; echo setup-ran >> $T/setup.log"
DEPLOY_REF=$c11 sh "$DEPLOY" > "$T/out15" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '^app=fake$' "$T/flag_seen" 2>/dev/null && grep -q '^started=20' "$T/flag_seen" && ok "빌드 중 표시 있음(app=fake, started=...)" || { bad "rc=$rc"; cat "$T/out15"; }
[ ! -e "$DEPLOY_FLAG" ] && ok "끝나고 지움" || bad "표시가 남음"

echo "16. 오래 걸리는 빌드 → 표시 파일 시각을 계속 새로 고침(watchdog 30분 규칙)"
base_env; c12=$(commit backend/app.py v12); rm -f "$T/refreshed"
export SETUP_CMD="touch -d '2000-01-01 00:00' '$DEPLOY_FLAG'; sleep 3; [ \$(stat -c %Y '$DEPLOY_FLAG') -gt 1000000000 ] && echo yes > $T/refreshed; true"
DEPLOY_REF=$c12 sh "$DEPLOY" > "$T/out16" 2>&1; rc=$?
[ $rc -eq 0 ] && [ -f "$T/refreshed" ] && [ ! -e "$DEPLOY_FLAG" ] && ok "시각 새로 고침, 끝나고 지움" || { bad "rc=$rc refreshed=$([ -f "$T/refreshed" ] && echo y || echo n)"; cat "$T/out16"; }

echo "17. 배포 취소(GitHub 취소처럼 프로세스 그룹에 TERM) → 표시 지움"
base_env; c13=$(commit backend/app.py v13)
export SETUP_CMD="sleep 30"
DEPLOY_REF=$c13 setsid sh "$DEPLOY" > "$T/out17" 2>&1 &
dpid=$!
for _ in $(seq 1 50); do [ -e "$DEPLOY_FLAG" ] && break; sleep 0.2; done
[ -e "$DEPLOY_FLAG" ] && ok "빌드 중 표시 있음" || bad "표시가 안 생김"
kill -TERM -- "-$dpid" 2>/dev/null || kill -TERM "$dpid"
wait "$dpid"; rc=$?
sleep 0.5
[ $rc -ne 0 ] && [ ! -e "$DEPLOY_FLAG" ] && ok "취소(exit $rc) 뒤 표시 지움" || { bad "rc=$rc 표시=$([ -e "$DEPLOY_FLAG" ] && echo 남음 || echo 없음)"; cat "$T/out17"; }
rm -f "$DEPLOY_FLAG"; git -C "$T/prod" reset -q --hard "$c13"

echo "18. 표시 폴더를 못 만듦 → 경고하고 배포는 계속 / DEPLOY_FLAG 빈 값이면 표시 안 함"
base_env; c14=$(commit backend/app.py v14)
DEPLOY_FLAG=/proc/no-such/deploying DEPLOY_REF=$c14 sh "$DEPLOY" > "$T/out18" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '::warning::배포 중 표시를 못 만들었어요' "$T/out18" && ok "경고 후 배포" || { bad "rc=$rc"; cat "$T/out18"; }
base_env; c15=$(commit backend/app.py v15)
DEPLOY_FLAG='' DEPLOY_REF=$c15 sh "$DEPLOY" > "$T/out18b" 2>&1; rc=$?
[ $rc -eq 0 ] && ! grep -q '배포 중 표시' "$T/out18b" && ok "빈 값이면 표시 안 함" || { bad "rc=$rc"; cat "$T/out18b"; }

echo "19. BUSY_APP: busy-count.sh(출력 '루다 써봄')에서 이 앱 칸만 씀"
base_env; c16=$(commit backend/app.py v16)
cat > "$T/fake-busy.sh" <<EOF
echo "\$@" >> $T/busy-args
echo "0 5"
EOF
BUSY_APP=ruda BUSY_COUNT_SH="$T/fake-busy.sh" DEPLOY_REF=$c16 sh "$DEPLOY" > "$T/out19" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '진행 중 작업 없음' "$T/out19" && grep -q "^$T/prod /nonexistent\$" "$T/busy-args" && ok "ruda = 첫 칸(0), 루다 폴더를 첫 인자로" || { bad "rc=$rc"; cat "$T/out19" "$T/busy-args"; }
c17=$(commit backend/app.py v17); before=$(head_prod)
BUSY_APP=sseobom BUSY_COUNT_SH="$T/fake-busy.sh" WAIT_MAX_MIN=0 DEPLOY_REF=$c17 sh "$DEPLOY" > "$T/out19b" 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q '진행 중 작업 5개' "$T/out19b" && [ "$(head_prod)" = "$before" ] && ok "sseobom = 둘째 칸(5) → 기다림 초과로 안 받음" || { bad "rc=$rc"; cat "$T/out19b"; }
BUSY_APP=nope DEPLOY_REF=$c17 sh "$DEPLOY" > "$T/out19c" 2>&1; rc=$?
[ $rc -eq 2 ] && ok "BUSY_APP 잘못 → exit 2" || { bad "rc=$rc"; cat "$T/out19c"; }

echo "20. BUSY_APP + 실제 laptop/watchdog/busy-count.sh(docker 없음/compose 없음 → -1 → 경고 후 진행)"
base_env
if [ -f "$HERE/../laptop/watchdog/busy-count.sh" ]; then
  BUSY_APP=ruda DEPLOY_REF=$c17 sh "$DEPLOY" > "$T/out20" 2>&1; rc=$?
  [ $rc -eq 0 ] && grep -q '::warning::진행 중 작업 수를 못 읽었어요' "$T/out20" && [ "$(head_prod)" = "$c17" ] && ok "실제 파일로 -1 → 경고 후 배포" || { bad "rc=$rc"; cat "$T/out20"; }
else bad "laptop/watchdog/busy-count.sh 없음(main 합치기 전?)"; fi

echo "21. 연결기 재시작(PID 파일, 가짜 Windows 명령): python만 끄면 반복 창이 다시 켬 → 작업 켜기 안 함, PowerShell·wmic 안 씀"
base_env
FB="$T/fakebin"; mkdir -p "$FB" "$T/win"
echo 111 > "$T/win/agent.pid"; echo 111 > "$T/alive"; : > "$T/win.log"
# cmd.exe /c "echo %LOCALAPPDATA%\x\agent.pid" → 가짜 Windows 경로, wslpath -u → 시험 폴더(% 경로 풀기 확인)
cat > "$FB/cmd.exe" <<'EOS'
#!/bin/sh
shift; printf '%s\r\n' "${1#echo }" | sed 's/%LOCALAPPDATA%/C:\\Fake/'
EOS
cat > "$FB/wslpath" <<EOS
#!/bin/sh
[ "\$1" = "-u" ] && [ "\$2" = 'C:\\Fake\\import-auto\\agent.pid' ] && echo "$T/win/agent.pid"
EOS
cat > "$FB/tasklist.exe" <<EOS
#!/bin/sh
pid=\$(printf '%s' "\$2" | tr -dc '0-9')
if grep -qx "\$pid" "$T/alive"; then printf '"python.exe","%s","Console","1","30,000 K"\r\n' "\$pid"
else printf 'INFO: No tasks are running which match the specified criteria.\r\n'; fi
EOS
# taskkill: 그 PID를 끄고, RESPAWN이 있으면 반복 창이 다시 켠 것처럼 새 PID를 적는다
cat > "$FB/taskkill.exe" <<EOS
#!/bin/sh
echo "taskkill \$*" >> "$T/win.log"; grep -vx "\$2" "$T/alive" > "$T/alive.n"; mv "$T/alive.n" "$T/alive"
if [ -s "$T/respawn" ]; then cat "$T/respawn" > "$T/win/agent.pid"; cat "$T/respawn" >> "$T/alive"; fi
EOS
# schtasks /Run: RUNPID가 있으면 새 연결기가 그 PID로 뜬 것처럼
cat > "$FB/schtasks.exe" <<EOS
#!/bin/sh
echo "schtasks \$*" >> "$T/win.log"
if [ "\$1" = /Run ] && [ -s "$T/runpid" ]; then cat "$T/runpid" > "$T/win/agent.pid"; cat "$T/runpid" >> "$T/alive"; fi
EOS
for x in powershell.exe wmic.exe; do printf '#!/bin/sh\necho "%s $*" >> "%s/win.log"\n' "$x" "$T" > "$FB/$x"; done
chmod +x "$FB"/*
echo 222 > "$T/respawn"; : > "$T/runpid"
c21=$(commit scripts/agent.py 'agent v21')
PATH="$FB:$PATH" AGENT_PIDFILE='%LOCALAPPDATA%\import-auto\agent.pid' DEPLOY_REF=$c21 sh "$DEPLOY" > "$T/out21" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q '연결기: 다시 켬' "$T/out21" && grep -q '새 연결기 PID 222(반복 창이 다시 켬)' "$T/out21" \
   && grep -q 'taskkill /PID 111 /F' "$T/win.log" && ! grep -q 'schtasks' "$T/win.log" && ! grep -q 'powershell\|wmic' "$T/win.log"; then
  ok "PID 111 끄고 반복 창의 새 PID 222 확인, 작업 켜기·PowerShell·wmic 안 씀"
else bad "rc=$rc"; cat "$T/out21"; cat "$T/win.log"; fi

echo "22. 반복 창도 작업 켜기도 새 연결기를 못 띄움 → 실패로 끝남"
base_env; : > "$T/win.log"; : > "$T/respawn"; : > "$T/runpid"
echo 333 > "$T/win/agent.pid"; echo 333 > "$T/alive"
c22=$(commit scripts/agent.py 'agent v22')
PATH="$FB:$PATH" AGENT_PIDFILE="$T/win/agent.pid" DEPLOY_REF=$c22 timeout 200 sh "$DEPLOY" > "$T/out22" 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q '재시작 실패' "$T/out22" && grep -q 'taskkill /PID 333 /F' "$T/win.log" && grep -q 'schtasks /Run' "$T/win.log" \
  && ok "옛 PID 끄고, 반복 없음 → 작업 켜기, 그래도 새 PID 없으면 실패" || { bad "rc=$rc"; cat "$T/out22"; cat "$T/win.log"; }

echo "23. 연결기가 꺼져 있음(PID 파일 없음) → 작업 켜기 → 새 PID 확인(WSL 경로 그대로)"
base_env; : > "$T/win.log"; : > "$T/respawn"; echo 444 > "$T/runpid"; rm -f "$T/win/agent.pid"; : > "$T/alive"
c23=$(commit scripts/agent.py 'agent v23')
PATH="$FB:$PATH" AGENT_PIDFILE="$T/win/agent.pid" DEPLOY_REF=$c23 sh "$DEPLOY" > "$T/out23" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '새 연결기 PID 444' "$T/out23" && ! grep -q taskkill "$T/win.log" && ok "작업 켜서 PID 444 확인" || { bad "rc=$rc"; cat "$T/out23"; cat "$T/win.log"; }

# ===================== 써봄(blog-auto) 경우 =====================

echo "24. SETUP_PATHS_REGEX(써봄): 앱 코드가 바뀔 때만 빌드, FORCE면 무관해도 빌드"
base_env; unset SETUP_SKIP_REGEX; export SETUP_PATHS_REGEX='^(backend/|frontend/|docker-compose[^/]*\.yml$|\.dockerignore$)'
c24=$(commit scripts/server/note.txt x); n0=$(runs)
DEPLOY_REF=$c24 sh "$DEPLOY" > "$T/out24" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c24" ] && [ "$(runs)" = "$n0" ] && grep -q '앱 코드 변경 없음' "$T/out24" && ok "앱 코드 아님 → 받기만, 빌드 건너뜀" || { bad "rc=$rc"; cat "$T/out24"; }
c24b=$(commit docker-compose.server.yml 'services: {}')
DEPLOY_REF=$c24b sh "$DEPLOY" > "$T/out24b" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && ok "compose 파일 변경 → 빌드" || { bad "rc=$rc runs=$(runs)"; cat "$T/out24b"; }
c24c=$(commit docs/x.md y)
FORCE=1 DRY_RUN=1 DEPLOY_REF=$c24c sh "$DEPLOY" > "$T/out24c" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '(dry-run) sh -c' "$T/out24c" && ok "FORCE면 무관한 변경이어도 빌드" || { bad "rc=$rc"; cat "$T/out24c"; }
git -C "$T/prod" merge -q --ff-only "$c24c"

echo "25. PRE_CMD(써봄 DB 덤프 자리): 맞는 파일이 바뀔 때만, 받기 전에, 실패하면 안 받음"
base_env; export PRE_PATHS_REGEX='^backend/alembic/versions/'
export PRE_CMD="echo \"\$(git rev-parse HEAD) \$DEPLOY_NEW\" >> $T/pre.log; [ ! -f $T/pre_fail ]"
rm -f "$T/pre.log" "$T/pre_fail"
c25=$(commit backend/app.py v25)
DEPLOY_REF=$c25 sh "$DEPLOY" > "$T/out25" 2>&1; rc=$?
[ $rc -eq 0 ] && [ ! -f "$T/pre.log" ] && ok "DB 변경 없음 → 준비 명령 안 돎" || { bad "rc=$rc"; cat "$T/out25"; }
before=$(head_prod); c25b=$(commit backend/alembic/versions/0001_x.py m1)
DEPLOY_REF=$c25b sh "$DEPLOY" > "$T/out25b" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(cat "$T/pre.log")" = "$before $c25b" ] && [ "$(head_prod)" = "$c25b" ] && grep -q '받기 전 준비: 함' "$T/out25b" \
  && ok "받기 전에(HEAD 옛 것) DEPLOY_NEW를 받아 돎" || { bad "rc=$rc"; cat "$T/out25b" "$T/pre.log"; }
before=$(head_prod); n0=$(runs); c25c=$(commit backend/alembic/versions/0002_x.py m2); touch "$T/pre_fail"
DEPLOY_REF=$c25c sh "$DEPLOY" > "$T/out25c" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$before" ] && [ "$(runs)" = "$n0" ] && [ ! -e "$DEPLOY_FLAG" ] && grep -q '아무것도 받지 않았어요' "$T/out25c" \
  && ok "준비 실패 → 안 받음, 빌드 안 함, 표시 지움" || { bad "rc=$rc"; cat "$T/out25c"; }
: > "$T/pre.log"
NO_PRE=1 DEPLOY_REF=$c25c sh "$DEPLOY" > "$T/out25d" 2>&1; rc=$?
[ $rc -eq 0 ] && [ ! -s "$T/pre.log" ] && [ "$(head_prod)" = "$c25c" ] && ok "NO_PRE → 준비 건너뛰고 받음" || { bad "rc=$rc"; cat "$T/out25d"; }

echo "26. BUSY_CMD가 숫자를 못 내면(옛 버전) BUSY_APP(busy-count.sh)으로 다시 셈"
base_env; c26=$(commit backend/app.py v26); before=$(head_prod)
BUSY_CMD='echo "No module named app.ops" >&2; exit 1' BUSY_APP=sseobom BUSY_COUNT_SH="$T/fake-busy.sh" WAIT_MAX_MIN=0 DEPLOY_REF=$c26 sh "$DEPLOY" > "$T/out26" 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q '진행 중 작업 5개' "$T/out26" && [ "$(head_prod)" = "$before" ] && ok "busy-count.sh 써봄 칸(5)으로 기다림" || { bad "rc=$rc"; cat "$T/out26"; }
BUSY_CMD='echo 0' BUSY_APP=sseobom BUSY_COUNT_SH="$T/fake-busy.sh" DEPLOY_REF=$c26 sh "$DEPLOY" > "$T/out26b" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '진행 중 작업 없음' "$T/out26b" && ok "BUSY_CMD가 숫자를 내면 그것을 씀(0)" || { bad "rc=$rc"; cat "$T/out26b"; }

echo "27. Windows 쪽 확인: .env의 연결기 주소 먼저(값은 안 찍음), 서비스별 재시작, WSL 안이 실패면 재시작 안 함"
FW="$T/fakewin"; mkdir -p "$FW"
# curl.exe: 10.9.8.7(연결기 주소)은 alt_ok가 있을 때만, 127.0.0.1은 win127_ok가 있을 때만 응답
cat > "$FW/curl.exe" <<EOS
#!/bin/sh
n=\$#; i=0; url=""
for a; do i=\$((i + 1)); if [ \$i -eq \$n ]; then url=\$a; fi; done
echo "\$url" >> "$T/curlexe.log"
case "\$url" in
  *10.9.8.7*) [ -f "$T/alt_ok" ] || exit 7; url=\$(printf '%s' "\$url" | sed 's/10\.9\.8\.7/127.0.0.1/') ;;
  *) [ -f "$T/win127_ok" ] || exit 7 ;;
esac
i=0; for a; do i=\$((i + 1)); if [ \$i -eq \$n ]; then set -- "\$@" "\$url"; else set -- "\$@" "\$a"; fi; done; shift \$n
exec curl "\$@"
EOS
printf '#!/bin/sh\necho "docker $*" >> "%s/docker.log"\n' "$T" > "$FW/docker"
chmod +x "$FW"/*
base_env; export HEALTH_TIMEOUT_SEC=1
export WIN_HEALTH_URLS="http://127.0.0.1:$PORT/api/health|true http://127.0.0.1:$PORT/login" WIN_HEALTH_RESTART="svc1 svc2" WIN_HEALTH_HOST_ENV=TRIAL_AGENT_API_BASE
printf 'OTHER=1\r\nTRIAL_AGENT_API_BASE="http://10.9.8.7:8000"\r\nTRIAL_AGENT_TOKEN=secret-token\r\n' > "$T/prod/.env"
touch "$T/alt_ok"; rm -f "$T/win127_ok"; : > "$T/curlexe.log"; : > "$T/docker.log"
PATH="$FW:$PATH" sh "$DEPLOY" > "$T/out27" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q '10.9.8.7' "$T/curlexe.log" && ! grep -q '10\.9\.8\.7\|secret-token' "$T/out27" && ! grep -q restart "$T/docker.log"; then
  ok "연결기 주소로 OK(127.0.0.1은 거부), 주소·토큰은 로그에 없음, 재시작 안 함"
else bad "rc=$rc"; cat "$T/out27" "$T/curlexe.log"; fi
rm -f "$T/alt_ok"; touch "$T/win127_ok"
PATH="$FW:$PATH" sh "$DEPLOY" > "$T/out27b" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '2번째 주소' "$T/out27b" && ok "연결기 주소는 안 되고 127.0.0.1만 돼도 OK" || { bad "rc=$rc"; cat "$T/out27b"; }
rm -f "$T/win127_ok"; : > "$T/docker.log"
PATH="$FW:$PATH" sh "$DEPLOY" > "$T/out27c" 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q 'compose restart svc1' "$T/docker.log" && grep -q 'compose restart svc2' "$T/docker.log" && grep -q 'health 확인 실패' "$T/out27c" \
  && ok "둘 다 안 됨 → 주소 순서대로 svc1·svc2 재시작 뒤에도 안 되면 실패" || { bad "rc=$rc"; cat "$T/out27c" "$T/docker.log"; }
: > "$T/docker.log"
HEALTH_URLS="http://127.0.0.1:$PORT/api/health|nope" PATH="$FW:$PATH" sh "$DEPLOY" > "$T/out27d" 2>&1; rc=$?
[ $rc -ne 0 ] && ! grep -q restart "$T/docker.log" && grep -q '다시 켜지 않아요' "$T/out27d" && ok "WSL 안 확인도 실패 → 재시작 안 함" || { bad "rc=$rc"; cat "$T/out27d" "$T/docker.log"; }
rm -f "$T/prod/.env"

# 작업 방식(써봄) 가짜 Windows: schtasks /End가 end_kills면 연결기를 끄고, /Run은 runpid로 새 연결기를 띄운다.
# schtasks_broken이면 schtasks가 전부 실패한다(러너에서 schtasks가 안 되는 경우)
FB2="$T/fakebin2"; mkdir -p "$FB2"; cp "$FB"/* "$FB2/"
cat > "$FB2/schtasks.exe" <<EOS
#!/bin/sh
echo "schtasks \$*" >> "$T/win.log"
[ -f "$T/schtasks_broken" ] && exit 1
if [ "\$1" = /End ] && [ -f "$T/end_kills" ]; then : > "$T/alive"; fi
if [ "\$1" = /Run ] && [ -s "$T/runpid" ]; then cat "$T/runpid" > "$T/win/agent.pid"; cat "$T/runpid" >> "$T/alive"; fi
exit 0
EOS
chmod +x "$FB2"/*
task_env() {
  base_env; export AGENT_PATHS_REGEX='^scripts/[^/]+\.(py|ps1)$' AGENT_TASK='fake 체험단 연결기' AGENT_RESTART=task
  unset AGENT_CMDLINE; export AGENT_PIDFILE="$T/win/agent.pid" AGENT_POLL_SEC=1 AGENT_START_WAIT_SEC=4
  : > "$T/win.log"; : > "$T/respawn"; : > "$T/runpid"; rm -f "$T/end_kills" "$T/schtasks_broken"
}

echo "28. 작업 방식(써봄): 작업 끝내기(실행기와 묶인 연결기 같이 꺼짐) → 켜기 → 새 PID 확인, taskkill·PowerShell·wmic 안 씀"
task_env; echo 501 > "$T/win/agent.pid"; echo 501 > "$T/alive"; touch "$T/end_kills"; echo 502 > "$T/runpid"
c28=$(commit scripts/run_trial_agent.ps1 'launcher v28')
PATH="$FB2:$PATH" DEPLOY_REF=$c28 sh "$DEPLOY" > "$T/out28" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q '새 연결기 PID 502' "$T/out28" && grep -q 'schtasks /End /TN fake 체험단 연결기' "$T/win.log" && grep -q 'schtasks /Run' "$T/win.log" \
   && ! grep -q 'taskkill\|powershell\|wmic' "$T/win.log" && grep -q '경고 0개' "$T/out28"; then
  ok ".ps1 변경 → 끝내기·켜기, 새 PID 502"
else bad "rc=$rc"; cat "$T/out28" "$T/win.log"; fi

echo "29. 작업을 끝내도 연결기가 남음(묶기 실패) → PID 파일의 그 PID만 끄고 켜기"
task_env; echo 511 > "$T/win/agent.pid"; printf '511\n999\n' > "$T/alive"; echo 512 > "$T/runpid"
c29=$(commit scripts/trial_agent.py 'agent v29')
PATH="$FB2:$PATH" DEPLOY_REF=$c29 sh "$DEPLOY" > "$T/out29" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q 'taskkill /PID 511 /F' "$T/win.log" && [ "$(grep -c taskkill "$T/win.log")" = 1 ] && grep -qx 999 "$T/alive" && grep -q '새 연결기 PID 512' "$T/out29"; then
  ok "남은 PID 511만 끔(다른 python 999는 그대로), 새 PID 512"
else bad "rc=$rc"; cat "$T/out29" "$T/win.log"; fi

echo "30. 러너에서 schtasks가 안 됨 → PID만 끄면 살아 있는 실행기가 다시 켬(경고)"
task_env; echo 521 > "$T/win/agent.pid"; echo 521 > "$T/alive"; touch "$T/schtasks_broken"; echo 522 > "$T/respawn"
c30=$(commit scripts/trial_agent.py 'agent v30')
PATH="$FB2:$PATH" DEPLOY_REF=$c30 sh "$DEPLOY" > "$T/out30" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '새 연결기 PID 522' "$T/out30" && grep -q '::warning::작업 켜기(schtasks)는 실패' "$T/out30" \
  && ok "PID 521 끔 → 실행기가 522로 다시 켬, 경고 남김" || { bad "rc=$rc"; cat "$T/out30" "$T/win.log"; }

echo "31. 작업 방식: 새 연결기가 안 뜸 → 실패 / PID 파일이 없던 첫 배포 → 끝내기·켜기로 새 PID"
task_env; echo 531 > "$T/win/agent.pid"; echo 531 > "$T/alive"; touch "$T/end_kills"
c31=$(commit scripts/trial_agent.py 'agent v31')
PATH="$FB2:$PATH" DEPLOY_REF=$c31 sh "$DEPLOY" > "$T/out31" 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q '::error::배포는 됐지만 연결기 재시작 실패' "$T/out31" && [ "$(head_prod)" = "$c31" ] && ok "새 PID 없음 → 실패로 알림(서버 배포는 됨)" || { bad "rc=$rc"; cat "$T/out31"; }
task_env; rm -f "$T/win/agent.pid"; : > "$T/alive"; touch "$T/end_kills"; echo 541 > "$T/runpid"
c31b=$(commit scripts/trial_agent.py 'agent v31b')
PATH="$FB2:$PATH" DEPLOY_REF=$c31b sh "$DEPLOY" > "$T/out31b" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '새 연결기 PID 541' "$T/out31b" && ! grep -q taskkill "$T/win.log" && ok "PID 파일 없음 → 끝내기·켜기 → PID 541" || { bad "rc=$rc"; cat "$T/out31b" "$T/win.log"; }
task_env; unset AGENT_PIDFILE; sh "$DEPLOY" > "$T/out31c" 2>&1; rc=$?
[ $rc -eq 2 ] && grep -q 'AGENT_PIDFILE' "$T/out31c" && ok "task 방식인데 AGENT_PIDFILE 없음 → exit 2" || { bad "rc=$rc"; cat "$T/out31c"; }

echo "32. 써봄 틀(templates/blog-auto/deploy.yml)의 설정 그대로: DB 덤프 → 받기 → 한 서비스씩 빌드 → 켜기 → 확인 → 연결기"
if python3 -c 'import yaml' 2>/dev/null; then
  task_env; unset SETUP_SKIP_REGEX
  # 틀의 env를 그대로 읽는다(${{ }}가 든 값은 GitHub이 채우는 것이라 뺀다)
  python3 - "$HERE/templates/blog-auto/deploy.yml" > "$T/tpl.env" <<'PY'
import shlex, sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
env = [s for s in doc["jobs"]["deploy"]["steps"] if "env" in s][0]["env"]
for k, v in env.items():
    if "${{" not in str(v):
        print(f"export {k}={shlex.quote(str(v))}")
PY
  . "$T/tpl.env"
  # 노트북 경로·주소만 시험용으로 바꾼다(명령·정규식·방식은 틀 그대로)
  export APP_DIR="$T/prod" HEALTH_URLS="http://127.0.0.1:$PORT/api/health http://127.0.0.1:$PORT/login" HEALTH_TIMEOUT_SEC=3
  export WIN_HEALTH_URLS="$HEALTH_URLS" AGENT_PIDFILE="$T/win/agent.pid" AGENT_START_WAIT_SEC=4 BUSY_COUNT_SH="$T/fake-busy.sh"
  [ "$DISK_MIN_FREE_GB" = "/:10 /var/lib/docker:10 /mnt/c:10 /mnt/d:20" ] && [ "$FIRST_FULL" = 1 ] && ok "틀: 디스크 기준 /·Docker·C·D, FIRST_FULL=1" || bad "틀의 DISK_MIN_FREE_GB/FIRST_FULL이 다름"
  export DISK_MIN_FREE_GB="$T:0"
  # 빌드·켜기 명령만 순서대로(restart·ps·exec는 뺌)
  build_order() { grep -E '^docker compose (build|up) ' "$T/docker.log" | sed 's/^docker compose //' | tr '\n' '|'; }
  want_order='build backend|build worker|build frontend|up -d --no-build|'
  FT="$T/faketpl"; mkdir -p "$FT"; cp "$FB2"/* "$FW/curl.exe" "$FT/"
  cat > "$FT/docker" <<EOS
#!/bin/sh
echo "docker \$*" >> "$T/docker.log"
case "\$*" in
  *"app.ops busy"*) echo 0 ;;
  *pg_dump*) head -c 4096 /dev/zero ;;
  "compose build "*) if [ -f "$T/build_fail_\$3" ]; then echo "빌드 오류 \$3"; exit 17; fi; echo "빌드 출력 \$3" ;;
  "compose up -d --no-build") echo "켜기 출력"; echo setup-ran >> "$T/setup.log" ;;
  *"up -d"*|*" build"*) echo "한꺼번에 빌드하면 안 됨: \$*"; exit 99 ;;
esac
EOS
  chmod +x "$FT"/*
  touch "$T/win127_ok"; : > "$T/docker.log"; rm -rf "$T/backups"; n0=$(runs)
  echo 601 > "$T/win/agent.pid"; echo 601 > "$T/alive"; touch "$T/end_kills"; echo 602 > "$T/runpid"
  (cd "$T/dev" && mkdir -p backend/alembic/versions && echo m > backend/alembic/versions/0034_x.py && echo a32 > scripts/trial_agent.py && git add -A && git commit -qm tpl && git push -q origin main)
  c32=$(git -C "$T/dev" rev-parse HEAD)
  PATH="$FT:$PATH" DEPLOY_REF=$c32 sh "$DEPLOY" > "$T/out32" 2>&1; rc=$?
  # shellcheck disable=SC2012 # 시험이 만든 덤프 하나를 찾는 것뿐
  dump=$(ls "$T/backups/before-$(printf %.7s "$c32")-"*.dump 2>/dev/null | head -n 1)
  if [ $rc -eq 0 ] && [ -n "$dump" ] && [ "$(stat -c %s "$dump")" = 4096 ] && [ "$(runs)" = $((n0 + 1)) ] && [ "$(head_prod)" = "$c32" ] \
     && grep -q '== sseobom 배포 시작' "$T/out32" && grep -q '진행 중 작업 없음' "$T/out32" && grep -q '빌드 출력 frontend' "$T/out32" \
     && [ "$(build_order)" = "$want_order" ] && grep -q '== 빌드: backend (지금 / 여유 [0-9.]*GB)' "$T/out32" \
     && grep -q 'schtasks /End /TN blog-auto 체험단 연결기' "$T/win.log" && grep -q '새 연결기 PID 602' "$T/out32" && grep -q '경고 0개' "$T/out32"; then
    ok "틀 설정으로 덤프(4096바이트)·빌드(backend → worker → frontend → 켜기)·확인·연결기 재시작"
  else bad "rc=$rc dump=$dump"; cat "$T/out32" "$T/docker.log" "$T/win.log"; fi
  # 덤프가 너무 작으면(실패) 받지 않는다
  sed -i 's/head -c 4096/head -c 10/' "$FT/docker"; before=$(head_prod)
  (cd "$T/dev" && echo m2 > backend/alembic/versions/0035_x.py && git add -A && git commit -qm tpl2 && git push -q origin main); c32b=$(git -C "$T/dev" rev-parse HEAD)
  PATH="$FT:$PATH" DEPLOY_REF=$c32b sh "$DEPLOY" > "$T/out32b" 2>&1; rc=$?
  [ $rc -ne 0 ] && [ "$(head_prod)" = "$before" ] && grep -q '아무것도 받지 않았어요' "$T/out32b" && ok "덤프가 1KB 미만 → 받지 않고 실패" || { bad "rc=$rc"; cat "$T/out32b"; }
  # 빌드가 중간에 실패(frontend) → 켜기(up)를 하지 않고 실패. 받기는 이미 됨
  sed -i 's/head -c 10/head -c 4096/' "$FT/docker"; : > "$T/docker.log"; n0=$(runs); touch "$T/build_fail_frontend"
  c32c=$(commit backend/app.py v32c)
  PATH="$FT:$PATH" DEPLOY_REF=$c32c sh "$DEPLOY" > "$T/out32c" 2>&1; rc=$?
  if [ $rc -ne 0 ] && [ "$(head_prod)" = "$c32c" ] && [ "$(runs)" = "$n0" ] && ! grep -q 'compose up' "$T/docker.log" \
     && grep -q 'compose build frontend' "$T/docker.log" && grep -q '빌드 실패: frontend' "$T/out32c" && [ "$(ok_ref)" = "$c32" ]; then
    ok "frontend 빌드 실패 → 켜기 안 함(컨테이너 그대로), 실패로 끝남, 성공 기록은 옛 커밋 그대로"
  else bad "rc=$rc"; cat "$T/out32c" "$T/docker.log"; fi
  # 같은 커밋으로 다시(새 커밋 없음) → 못 끝낸 빌드를 처음부터 다시
  rm -f "$T/build_fail_frontend"; : > "$T/docker.log"
  PATH="$FT:$PATH" DEPLOY_REF=$c32c sh "$DEPLOY" > "$T/out32d" 2>&1; rc=$?
  if [ $rc -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && [ "$(build_order)" = "$want_order" ] && grep -q '끝까지 성공하지 못한 배포' "$T/out32d" && [ "$(ok_ref)" = "$c32c" ]; then
    ok "다음 실행: 새 커밋이 없어도 세 서비스 다시 빌드 → 켜기, 성공 기록 갱신"
  else bad "rc=$rc order=$(build_order)"; cat "$T/out32d" "$T/docker.log"; fi
else
  echo "  - python3 yaml이 없어 건너뜀"
fi

# ===================== 2026-12-02 장애 뒤 더한 것 =====================

echo "33. 디스크 여유 모자람 → 받기·준비·빌드 전에 실패, 작업 트리·표시 파일 그대로 / dry-run도 확인하고 찍음"
base_env; c33=$(commit backend/app.py v33); before=$(head_prod); n0=$(runs); rm -f "$T/pre.log"
export PRE_CMD="echo pre >> $T/pre.log" DISK_MIN_FREE_GB="$T:0 $T:99999999"
DEPLOY_REF=$c33 sh "$DEPLOY" > "$T/out33" 2>&1; rc=$?
if [ $rc -ne 0 ] && [ "$(head_prod)" = "$before" ] && [ "$(runs)" = "$n0" ] && [ ! -f "$T/pre.log" ] && [ ! -e "$DEPLOY_FLAG" ] \
   && ! grep -q '배포 중 표시 만듦' "$T/out33" && grep -q '::error::디스크 여유가 모자라요' "$T/out33" && grep -q "디스크 여유: $T [0-9.]*GB (기준 99999999GB) ← 모자람" "$T/out33" \
   && [ -z "$(git -C "$T/prod" status --porcelain)" ]; then
  ok "exit $rc, 안 받음·준비 안 돎·빌드 안 함·표시 안 만듦, 지금 여유를 찍음"
else bad "rc=$rc"; cat "$T/out33"; fi
DRY_RUN=1 DEPLOY_REF=$c33 sh "$DEPLOY" > "$T/out33b" 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q "디스크 여유: $T " "$T/out33b" && grep -q '::error::디스크 여유가 모자라요' "$T/out33b" && ok "dry-run에서도 여유를 찍고 모자라면 실패로 알림" || { bad "rc=$rc"; cat "$T/out33b"; }
# 받을 것·빌드할 것이 없으면(이미 반영됨) 모자라도 경고만
DEPLOY_REF=$before sh "$DEPLOY" > "$T/out33c" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '::warning::디스크 여유가 모자라요' "$T/out33c" && ok "할 일이 없을 때는 경고만(응답 확인은 함)" || { bad "rc=$rc"; cat "$T/out33c"; }

echo "34. 디스크 여유 충분 → 지금과 같음(없는 경로는 건너뜀) / 기본값은 / · Docker · C · D / 잘못 쓴 설정 → exit 2"
base_env; export DISK_MIN_FREE_GB="$T:0 /no/such/path:50"
DEPLOY_REF=$c33 sh "$DEPLOY" > "$T/out34" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c33" ] && [ "$(runs)" = $((n0 + 1)) ] && grep -q '/no/such/path 없음(건너뜀)' "$T/out34" && grep -q "디스크 여유: $T [0-9.]*GB (기준 0GB)" "$T/out34" \
  && ok "받고 빌드함, 여유를 찍음" || { bad "rc=$rc"; cat "$T/out34"; }
base_env; unset DISK_MIN_FREE_GB; DRY_RUN=1 sh "$DEPLOY" > "$T/out34b" 2>&1
grep -q '디스크 여유: / .*(기준 10GB)' "$T/out34b" && grep -q '디스크 여유: /mnt/c.*기준 10GB\|디스크 여유: /mnt/c 없음' "$T/out34b" && grep -q '디스크 여유: /mnt/d.*기준 20GB\|디스크 여유: /mnt/d 없음' "$T/out34b" \
  && grep -q '디스크 여유: /var/lib/docker' "$T/out34b" && ok "기본값: / 10GB, /var/lib/docker, /mnt/c 10GB, /mnt/d 20GB" || { bad "기본값 출력 이상"; cat "$T/out34b"; }
base_env; DISK_MIN_FREE_GB="/:abc" sh "$DEPLOY" > "$T/out34c" 2>&1; rc=$?
[ $rc -eq 2 ] && ok "숫자가 아닌 기준 → exit 2" || { bad "rc=$rc"; cat "$T/out34c"; }
base_env; DISK_MIN_FREE_GB="" DEPLOY_REF=$c33 sh "$DEPLOY" > "$T/out34d" 2>&1; rc=$?
[ $rc -eq 0 ] && ! grep -q '디스크 여유' "$T/out34d" && ok "빈 값이면 확인 안 함" || { bad "rc=$rc"; cat "$T/out34d"; }

echo "35. 받기 뒤 빌드 실패 → 다음 실행(새 커밋 없음)에서 다시 빌드·연결기 재시작 계획, 성공하면 기록"
base_env; before_ok=$(ok_ref)
(cd "$T/dev" && echo v35 > backend/app.py && echo 'agent v35' > scripts/agent.py && git add -A && git commit -qm c35 && git push -q origin main); c35=$(git -C "$T/dev" rev-parse HEAD)
n0=$(runs)
AGENT_PATHS_REGEX='' SETUP_CMD='echo 빌드가 죽음; exit 1' DEPLOY_REF=$c35 sh "$DEPLOY" > "$T/out35" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$c35" ] && [ "$(ok_ref)" = "$before_ok" ] && [ ! -e "$DEPLOY_FLAG" ] && [ -z "$(git -C "$T/prod" status --porcelain)" ] \
  && ok "빌드 실패: 받기는 됨(HEAD 새 커밋), 성공 기록은 그대로, 작업 트리 깨끗" || { bad "rc=$rc"; cat "$T/out35"; }
DRY_RUN=1 DEPLOY_REF=$c35 sh "$DEPLOY" > "$T/out35b" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '끝까지 성공하지 못한 배포' "$T/out35b" && grep -q '(dry-run) sh -c' "$T/out35b" && grep -q 'schtasks.exe /End /TN "fake 연결기"' "$T/out35b" && [ "$(ok_ref)" = "$before_ok" ] \
  && ok "dry-run: 새 커밋이 없어도 빌드·연결기 재시작 계획이 나옴(기록은 안 바꿈)" || { bad "rc=$rc"; cat "$T/out35b"; }
AGENT_PATHS_REGEX='' DEPLOY_REF=$c35 sh "$DEPLOY" > "$T/out35c" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && [ "$(ok_ref)" = "$c35" ] && grep -q '새 커밋 없음' "$T/out35c" && grep -q "성공 기록: $(printf %.7s "$c35")" "$T/out35c" \
  && ok "다시 실행: 새 커밋 없음인데도 빌드함 → 성공 기록 = 새 커밋" || { bad "rc=$rc runs=$(runs)"; cat "$T/out35c"; }
DEPLOY_REF=$c35 sh "$DEPLOY" > "$T/out35d" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && grep -q '빌드·실행 건너뜀' "$T/out35d" && ok "한 번 더: 이제 할 일 없음" || { bad "rc=$rc"; cat "$T/out35d"; }
# health 실패도 성공이 아니다 → 문서만 바뀐 다음 배포에서도 다시 빌드
c35e=$(commit backend/app.py v35e)
HEALTH_URLS="http://127.0.0.1:$PORT/api/health|nope" DEPLOY_REF=$c35e sh "$DEPLOY" > "$T/out35e" 2>&1; rc=$?
c35f=$(commit docs/z.md z); n0=$(runs)
DEPLOY_REF=$c35f sh "$DEPLOY" > "$T/out35f" 2>&1; rc2=$?
[ $rc -ne 0 ] && [ $rc2 -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && [ "$(ok_ref)" = "$c35f" ] && ok "health 실패 뒤 문서만 바뀐 배포 → 못 끝낸 백엔드 변경 때문에 다시 빌드" || { bad "rc=$rc rc2=$rc2"; cat "$T/out35f"; }

echo "36. 성공 기록이 없을 때: 기본은 예전처럼(HEAD부터), 빌드 없이 지나가면 기록을 만들지 않음 / FIRST_FULL이면 한 번 전부"
# 지금 노트북의 써봄과 같은 상태를 만든다: 기록 없음 + HEAD는 이미 새 커밋(이미지는 옛 것)
base_env; git -C "$T/prod" update-ref -d refs/infra-deploy/last-ok; n0=$(runs)
sh "$DEPLOY" > "$T/out36" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(runs)" = "$n0" ] && [ -z "$(ok_ref)" ] && grep -q '마지막 성공 배포 기록 없음' "$T/out36" && grep -q '성공 기록은 아직 만들지 않아요' "$T/out36" \
  && ok "기본: 새 커밋 없음 → 아무것도 안 함(예전과 같음), 기록도 안 만듦" || { bad "rc=$rc"; cat "$T/out36"; }
c36=$(commit docs/w.md w)
DEPLOY_REF=$c36 sh "$DEPLOY" > "$T/out36b" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c36" ] && [ "$(runs)" = "$n0" ] && [ -z "$(ok_ref)" ] \
  && ok "기본: 문서만 바뀐 커밋 → 받기만(예전과 같음), 빌드를 안 했으니 기록을 만들지 않음" || { bad "rc=$rc"; cat "$T/out36b"; }
FIRST_FULL=1 DRY_RUN=1 sh "$DEPLOY" > "$T/out36c" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '성공 기록이 없는 첫 배포(FIRST_FULL)' "$T/out36c" && grep -q '(dry-run) sh -c' "$T/out36c" && grep -q 'schtasks.exe /End' "$T/out36c" && [ -z "$(ok_ref)" ] \
  && ok "FIRST_FULL dry-run: 새 커밋이 없어도 빌드·연결기 재시작 계획" || { bad "rc=$rc"; cat "$T/out36c"; }
AGENT_PATHS_REGEX='' FIRST_FULL=1 sh "$DEPLOY" > "$T/out36d" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && [ "$(ok_ref)" = "$c36" ] && ok "FIRST_FULL 실제: 빌드함 → 성공 기록 생김" || { bad "rc=$rc"; cat "$T/out36d"; }
FIRST_FULL=1 sh "$DEPLOY" > "$T/out36e" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && ! grep -q 'FIRST_FULL' "$T/out36e" && ok "기록이 생긴 뒤에는 FIRST_FULL이 있어도 보통 배포" || { bad "rc=$rc"; cat "$T/out36e"; }

echo "37. 성공 기록이 없을 때 FORCE(수동) → 빌드하고 기록 / 기록이 조상이 아니면 경고하고 HEAD부터"
base_env; git -C "$T/prod" update-ref -d refs/infra-deploy/last-ok; n0=$(runs)
AGENT_PATHS_REGEX='' FORCE=1 sh "$DEPLOY" > "$T/out37" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && [ "$(ok_ref)" = "$c36" ] && ok "FORCE: 새 커밋 없어도 빌드 → 성공 기록 생김" || { bad "rc=$rc"; cat "$T/out37"; }
orphan=$(git -C "$T/prod" commit-tree -m orphan "$(git -C "$T/prod" rev-parse 'HEAD^{tree}')")
git -C "$T/prod" update-ref refs/infra-deploy/last-ok "$orphan"
c37=$(commit backend/app.py v37)
DEPLOY_REF=$c37 sh "$DEPLOY" > "$T/out37b" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '::warning::마지막 성공 배포 기록.*조상이 아니에요' "$T/out37b" && [ "$(runs)" = $((n0 + 2)) ] && [ "$(ok_ref)" = "$c37" ] \
  && ok "경고 후 HEAD부터 세어 배포, 기록을 바로잡음" || { bad "rc=$rc"; cat "$T/out37b"; }
# ===================== My GPT(비공개 저장소, 연결기·진행 중 작업 없음) =====================

# 러너가 actions/checkout으로 받아 둔 폴더 흉내: origin/main이 있는 clone. 새 커밋을 만든 뒤 src_sync로 맞춘다
git clone -q "$T/origin.git" "$T/src38"
src_sync() { git -C "$T/src38" fetch -q origin; }
# 운영 폴더의 origin은 못 가는 곳으로(비공개 저장소 + 로그인 없는 WSL git 흉내). 시험 뒤 되돌린다
git -C "$T/prod" remote set-url origin "$T/no-such-remote.git"

echo "38. DEPLOY_SRC_DIR: origin에 못 가도 러너가 받은 폴더에서 가져와 받음 / 폴더가 없거나 그 커밋이 없으면 받지 않고 실패"
base_env; n0=$(runs)
c38=$(commit backend/app.py v38); src_sync
DEPLOY_REF=$c38 sh "$DEPLOY" > "$T/out38z" 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q 'git fetch에 실패' "$T/out38z" && [ "$(runs)" = "$n0" ] && ok "DEPLOY_SRC_DIR 없이는 fetch 실패(비공개 흉내가 맞음)" || { bad "rc=$rc"; cat "$T/out38z"; }
DEPLOY_SRC_DIR="$T/src38" DEPLOY_REF=$c38 sh "$DEPLOY" > "$T/out38" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ "$(head_prod)" = "$c38" ] && [ "$(runs)" = $((n0 + 1)) ] && grep -q '러너가 받은 폴더' "$T/out38" \
   && [ "$(git -C "$T/prod" rev-parse origin/main)" = "$c38" ]; then
  ok "로컬 폴더에서 가져와 받고 빌드, origin/main 자리도 그 커밋"
else bad "rc=$rc"; cat "$T/out38"; fi
c38b=$(commit backend/app.py v38b); before=$(head_prod)
DEPLOY_SRC_DIR="$T/src38" DEPLOY_REF=$c38b sh "$DEPLOY" > "$T/out38b" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$before" ] && grep -q '받을 커밋을 못 찾았어요' "$T/out38b" && ok "러너 폴더에 그 커밋이 없음 → 받지 않고 실패" || { bad "rc=$rc"; cat "$T/out38b"; }
DEPLOY_SRC_DIR="$T/none38" DEPLOY_REF=$c38b sh "$DEPLOY" > "$T/out38c" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$before" ] && grep -q '러너가 받은 앱 저장소 폴더가 없어요' "$T/out38c" && ok "러너 폴더 없음 → 받지 않고 실패" || { bad "rc=$rc"; cat "$T/out38c"; }
src_sync
DEPLOY_SRC_DIR="$T/src38" sh "$DEPLOY" > "$T/out38d" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c38b" ] && ok "DEPLOY_REF 없이(수동) → 러너 폴더의 main 끝을 받음" || { bad "rc=$rc"; cat "$T/out38d"; }

echo "39. My GPT 틀(templates/my-gpt/deploy.yml)의 설정 그대로: 첫 배포는 전부 → 받기 → 이미지 하나 빌드 → 켜기 → /health"
if python3 -c 'import yaml' 2>/dev/null; then
  base_env; unset SETUP_SKIP_REGEX AGENT_PATHS_REGEX AGENT_TASK AGENT_CMDLINE DISK_MIN_FREE_GB
  python3 - "$HERE/templates/my-gpt/deploy.yml" > "$T/tpl39.env" <<'PY'
import shlex, sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
job = doc["jobs"]["deploy"]
assert job["runs-on"] == ["self-hosted", "mygpt-laptop"], job["runs-on"]
assert set(doc[True]) == {"workflow_run", "workflow_dispatch"}, doc[True]
env = [s for s in job["steps"] if "env" in s][0]["env"]
for k, v in env.items():
    if "${{" not in str(v):
        print(f"export {k}={shlex.quote(str(v))}")
PY
  rc=$?
  . "$T/tpl39.env"
  if [ $rc -eq 0 ] && [ "$APP_NAME" = mygpt ] && [ "$APP_DIR" = /mnt/d/prod/my-gpt ] && [ "$FIRST_FULL" = 1 ] \
     && [ "$HEALTH_URLS" = 'http://127.0.0.1:8200/health|true' ] && [ "$WIN_HEALTH_URLS" = 'http://127.0.0.1:8200/health' ] \
     && [ -z "${DISK_MIN_FREE_GB+x}" ] && ! grep -Eq '^export (BUSY_|AGENT_|PRE_|DISK_MIN_FREE_GB|DEPLOY_GIT)' "$T/tpl39.env" \
     && grep -q 'DEPLOY_SRC_DIR: \${{ github.workspace }}/.src' "$HERE/templates/my-gpt/deploy.yml"; then
    ok "틀: 러너 mygpt-laptop, workflow_run·workflow_dispatch만, 운영 폴더·8200/health, FIRST_FULL=1, 디스크는 기본값, 연결기·진행 중 작업·준비 명령 없음"
  else bad "틀의 값이 다름(rc=$rc)"; cat "$T/tpl39.env"; fi
  # 노트북 경로·주소만 시험용으로 바꾼다(명령·정규식은 틀 그대로)
  echo '{"ok":true}' > "$T/www/health"
  export APP_DIR="$T/prod" HEALTH_URLS="http://127.0.0.1:$PORT/health|true" HEALTH_TIMEOUT_SEC=3 WIN_HEALTH_URLS="http://127.0.0.1:$PORT/health"
  export DISK_MIN_FREE_GB="$T:0" DEPLOY_SRC_DIR="$T/src38"
  FT39="$T/faketpl39"; mkdir -p "$FT39"; cp "$FW/curl.exe" "$FT39/"
  cat > "$FT39/docker" <<EOS
#!/bin/sh
echo "docker \$*" >> "$T/docker.log"
case "\$*" in
  "compose build my-gpt") if [ -f "$T/build_fail_39" ]; then echo "빌드 오류"; exit 17; fi; echo "빌드 출력 my-gpt" ;;
  "compose up -d --no-build") echo "켜기 출력"; echo setup-ran >> "$T/setup.log" ;;
  *"up -d"*|*" build"*) echo "틀과 다른 빌드·켜기: \$*"; exit 99 ;;
esac
EOS
  chmod +x "$FT39"/*
  order39() { grep -E '^docker compose (build|up|restart) ' "$T/docker.log" | sed 's/^docker compose //' | tr '\n' '|'; }
  want39='build my-gpt|up -d --no-build|'
  printf 'COMPOSE_FILE=compose.yml:compose.server.yml\nMYGPT_EFFORT=low\n' > "$T/prod/.env"
  touch "$T/win127_ok"

  # 첫 배포: 성공 기록 없음 + 문서만 바뀜 → FIRST_FULL로 빌드·켜기
  git -C "$T/prod" update-ref -d refs/infra-deploy/last-ok; : > "$T/docker.log"; n0=$(runs)
  c39=$(commit docs/SERVER.md d39); src_sync
  PATH="$FT39:$PATH" DEPLOY_REF=$c39 sh "$DEPLOY" > "$T/out39" 2>&1; rc=$?
  if [ $rc -eq 0 ] && [ "$(head_prod)" = "$c39" ] && [ "$(runs)" = $((n0 + 1)) ] && [ "$(order39)" = "$want39" ] && [ "$(ok_ref)" = "$c39" ] \
     && grep -q '== mygpt 배포 시작' "$T/out39" && grep -q 'FIRST_FULL' "$T/out39" && grep -q '러너가 받은 폴더' "$T/out39" \
     && grep -q '== 빌드: my-gpt (지금 / 여유 [0-9.]*GB)' "$T/out39" && grep -q '빌드 출력 my-gpt' "$T/out39" && grep -q '경고 0개' "$T/out39"; then
    ok "첫 배포(기록 없음): 문서만 바뀌어도 빌드 my-gpt → 켜기 → 확인, 성공 기록 생김"
  else bad "rc=$rc order=$(order39)"; cat "$T/out39" "$T/docker.log"; fi
  # 문서·시험·예시 파일만 → 받기만
  : > "$T/docker.log"; n0=$(runs)
  commit tests/test_api.py t39 > /dev/null; commit .env.server.example e39 > /dev/null; c39b=$(commit docs/SERVER.md d39b); src_sync
  PATH="$FT39:$PATH" DEPLOY_REF=$c39b sh "$DEPLOY" > "$T/out39b" 2>&1; rc=$?
  [ $rc -eq 0 ] && [ "$(head_prod)" = "$c39b" ] && [ "$(runs)" = "$n0" ] && [ -z "$(order39)" ] && [ "$(ok_ref)" = "$c39b" ] \
    && ok "문서·시험·예시 파일만 바뀜 → 받기만(빌드 없음)" || { bad "rc=$rc order=$(order39)"; cat "$T/out39b"; }
  # 이미지에 들어가는 파일마다 빌드
  for f39 in app/main.py requirements.txt Dockerfile compose.server.yml .dockerignore; do
    : > "$T/docker.log"; n0=$(runs); c39c=$(commit "$f39" "x39 $f39"); src_sync
    PATH="$FT39:$PATH" DEPLOY_REF=$c39c sh "$DEPLOY" > "$T/out39c" 2>&1; rc=$?
    [ $rc -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && [ "$(order39)" = "$want39" ] && ok "$f39 변경 → 빌드·켜기" || { bad "$f39 rc=$rc order=$(order39)"; cat "$T/out39c"; }
  done
  # .env에 COMPOSE_FILE이 없으면(메모리 한도 없이 뜸) 빌드 전에 멈춤. .env 값은 찍지 않음
  printf 'MYGPT_EFFORT=secret-looking-value\n' > "$T/prod/.env"; : > "$T/docker.log"; n0=$(runs); c39d=$(commit app/main.py x39d); src_sync
  PATH="$FT39:$PATH" DEPLOY_REF=$c39d sh "$DEPLOY" > "$T/out39d" 2>&1; rc=$?
  [ $rc -ne 0 ] && [ "$(runs)" = "$n0" ] && [ -z "$(order39)" ] && grep -q 'COMPOSE_FILE=compose.yml:compose.server.yml 줄이 없어요' "$T/out39d" \
    && ! grep -q 'secret-looking-value' "$T/out39d" && [ "$(ok_ref)" = "$c39c" ] \
    && ok ".env에 COMPOSE_FILE 없음 → 빌드·켜기 안 하고 실패, 값은 안 찍음" || { bad "rc=$rc order=$(order39)"; cat "$T/out39d"; }
  # 빌드 실패 → 켜지 않음. 고친 뒤 같은 커밋으로 다시 → 못 끝낸 빌드를 다시
  printf 'COMPOSE_FILE=compose.yml:compose.server.yml\n' > "$T/prod/.env"; : > "$T/docker.log"; touch "$T/build_fail_39"
  PATH="$FT39:$PATH" DEPLOY_REF=$c39d sh "$DEPLOY" > "$T/out39e" 2>&1; rc=$?
  [ $rc -ne 0 ] && [ "$(order39)" = 'build my-gpt|' ] && grep -q '빌드 실패: my-gpt' "$T/out39e" && [ "$(ok_ref)" = "$c39c" ] \
    && ok "빌드 실패 → 켜기 안 함(컨테이너 그대로), 성공 기록은 옛 커밋" || { bad "rc=$rc order=$(order39)"; cat "$T/out39e"; }
  rm -f "$T/build_fail_39"; : > "$T/docker.log"; n0=$(runs)
  PATH="$FT39:$PATH" DEPLOY_REF=$c39d sh "$DEPLOY" > "$T/out39f" 2>&1; rc=$?
  [ $rc -eq 0 ] && [ "$(runs)" = $((n0 + 1)) ] && [ "$(order39)" = "$want39" ] && [ "$(ok_ref)" = "$c39d" ] && grep -q '끝까지 성공하지 못한 배포' "$T/out39f" \
    && ok "다음 실행: 새 커밋이 없어도 다시 빌드 → 켜기, 성공 기록 갱신" || { bad "rc=$rc order=$(order39)"; cat "$T/out39f"; }
  # Windows 쪽에서만 안 닿음 → my-gpt만 한 번 재시작, 그래도 안 되면 실패
  rm -f "$T/win127_ok"; : > "$T/docker.log"; c39g=$(commit app/main.py x39g); src_sync
  PATH="$FT39:$PATH" DEPLOY_REF=$c39g sh "$DEPLOY" > "$T/out39g" 2>&1; rc=$?
  [ $rc -ne 0 ] && [ "$(order39)" = "${want39}restart my-gpt|" ] && ok "Windows 쪽만 실패 → my-gpt 한 번 재시작 뒤에도 안 되면 실패로 알림" || { bad "rc=$rc order=$(order39)"; cat "$T/out39g"; }
  touch "$T/win127_ok"
  # dry-run: 아무것도 안 바꿈
  : > "$T/docker.log"; c39h=$(commit app/main.py x39h); src_sync; before=$(head_prod)
  PATH="$FT39:$PATH" DEPLOY_REF=$c39h DRY_RUN=1 sh "$DEPLOY" > "$T/out39h" 2>&1; rc=$?
  [ $rc -eq 0 ] && [ "$(head_prod)" = "$before" ] && [ -z "$(order39)" ] && grep -q '(dry-run)' "$T/out39h" && ok "dry-run: 받기·빌드 없이 할 일만 찍음" || { bad "rc=$rc"; cat "$T/out39h"; }
  rm -f "$T/prod/.env"
else
  echo "  - python3 yaml이 없어 건너뜀"
fi
git -C "$T/prod" remote set-url origin "$T/origin.git"

echo "40. 배포 기록(그라파나 .prom): 성공·건너뜀·실패(바꾼 뒤/바꾸기 전)·dry-run·폴더 없음·끔"
DM="$T/dm"; PF="$DM/deploy-fake.prom"
# m <지표 줄 앞부분(라벨까지)>: 그 줄의 값(없으면 빈 값)
m() { awk -v p="$1" 'index($0, p " ") == 1 { print substr($0, length(p) + 2); exit }' "$PF" 2>/dev/null; }
L='app="fake"'
# 형식: 주석(# TYPE) 또는 이름{라벨} 숫자 / BOM·CR 없음 / .tmp 안 남음 / HELP 없음
prom_ok() {
  [ -f "$PF" ] && [ "$(head -c 3 "$PF" | od -An -tx1 | tr -d ' ')" != efbbbf ] && ! grep -q "$(printf '\r')" "$PF" \
    && ! grep -q '^# HELP' "$PF" && [ ! -e "$PF.tmp" ] \
    && ! grep -Ev '^# TYPE [a-z_]+ (gauge|counter)$|^[a-z_]+\{app="fake"(,[a-z]+="[0-9a-z]+")?\} [0-9]+$' "$PF" | grep -q .
}
base_env; unset DEPLOY_SRC_DIR DEPLOY_SRC_REF   # 39(My GPT 틀)가 남긴 값
rm -f "$PF"; c40a=$(commit backend/app.py x40a)
DEPLOY_REF=$c40a sh "$DEPLOY" > "$T/out40a" 2>&1; rc=$?
if [ $rc -eq 0 ] && prom_ok && [ "$(m "infra_deploy_last_success{$L}")" = 1 ] && [ "$(m "infra_deploy_last_changed{$L}")" = 1 ] \
   && [ "$(m "infra_deploy_total{$L,result=\"success\"}")" = 1 ] && [ "$(m "infra_deploy_total{$L,result=\"skipped\"}")" = 0 ] \
   && [ "$(m "infra_deploy_total{$L,result=\"failure\"}")" = 0 ] && [ "$(m "infra_deploy_info{$L,commit=\"$(printf %.7s "$c40a")\"}")" = 1 ] \
   && [ -n "$(m "infra_deploy_last_duration_seconds{$L}")" ] && [ "$(m "infra_deploy_last_success_timestamp_seconds{$L}")" = "$(m "infra_deploy_last_timestamp_seconds{$L}")" ] \
   && grep -q '배포 기록(그라파나):.*success' "$T/out40a"; then
  ok "성공: deploy-fake.prom(success 1, changed 1, 커밋 $(printf %.7s "$c40a"), 형식·BOM·.tmp 확인)"
else bad "rc=$rc"; cat "$T/out40a"; cat "$PF"; fi
ok_ts=$(m "infra_deploy_last_success_timestamp_seconds{$L}")
sleep 1
DEPLOY_REF=$c40a sh "$DEPLOY" > "$T/out40b" 2>&1; rc=$?
[ $rc -eq 0 ] && prom_ok && [ "$(m "infra_deploy_last_success{$L}")" = 1 ] && [ "$(m "infra_deploy_last_changed{$L}")" = 0 ] \
  && [ "$(m "infra_deploy_total{$L,result=\"skipped\"}")" = 1 ] && [ "$(m "infra_deploy_total{$L,result=\"success\"}")" = 1 ] \
  && [ "$(m "infra_deploy_last_success_timestamp_seconds{$L}")" = "$ok_ts" ] && [ "$(m "infra_deploy_last_timestamp_seconds{$L}")" -gt "$ok_ts" ] \
  && ok "같은 커밋 다시 → skipped(성공 1, changed 0), 마지막 '실제 성공' 시각은 그대로" || { bad "rc=$rc"; cat "$T/out40b"; cat "$PF"; }
c40c=$(commit backend/app.py x40c)
HEALTH_URLS="http://127.0.0.1:$PORT/api/health|nope" DEPLOY_REF=$c40c sh "$DEPLOY" > "$T/out40c" 2>&1; rc=$?
[ $rc -ne 0 ] && prom_ok && [ "$(m "infra_deploy_last_success{$L}")" = 0 ] && [ "$(m "infra_deploy_last_changed{$L}")" = 1 ] \
  && [ "$(m "infra_deploy_total{$L,result=\"failure\"}")" = 1 ] && [ "$(m "infra_deploy_total{$L,result=\"success\"}")" = 1 ] \
  && [ "$(m "infra_deploy_last_success_timestamp_seconds{$L}")" = "$ok_ts" ] && [ "$(m "infra_deploy_info{$L,commit=\"$(printf %.7s "$c40c")\"}")" = 1 ] \
  && ok "받은 뒤 health 실패 → failure(성공 0, changed 1, 커밋은 받은 것), 배포는 그대로 실패(exit $rc)" || { bad "rc=$rc"; cat "$T/out40c"; cat "$PF"; }
echo local >> "$T/prod/backend/app.py"; c40d=$(commit backend/app.py x40d)
DEPLOY_REF=$c40d sh "$DEPLOY" > "$T/out40d" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(m "infra_deploy_last_success{$L}")" = 0 ] && [ "$(m "infra_deploy_last_changed{$L}")" = 0 ] \
  && [ "$(m "infra_deploy_total{$L,result=\"failure\"}")" = 2 ] \
  && ok "바꾸기 전에 실패(작업 트리 더러움) → failure, changed 0" || { bad "rc=$rc"; cat "$T/out40d"; cat "$PF"; }
git -C "$T/prod" checkout -q -- backend/app.py
before40=$(cat "$PF")
DRY_RUN=1 DEPLOY_REF=$c40d sh "$DEPLOY" > "$T/out40e" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(cat "$PF")" = "$before40" ] && grep -q '(dry-run) 배포 기록(그라파나)은 쓰지 않아요' "$T/out40e" \
  && ok "dry-run → 기록 안 씀(파일 그대로)" || { bad "rc=$rc"; cat "$T/out40e"; }
DEPLOY_METRICS_DIR="$T/no-such-dir" DEPLOY_REF=$c40d sh "$DEPLOY" > "$T/out40f" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c40d" ] && grep -q '::warning::배포 기록 폴더가 없거나 못 써요' "$T/out40f" && [ ! -e "$T/no-such-dir" ] \
  && ok "기록 폴더 없음 → 경고 한 줄, 배포는 성공(폴더를 만들지 않음)" || { bad "rc=$rc"; cat "$T/out40f"; }
c40g=$(commit backend/app.py x40g)
if [ "$(id -u)" != 0 ]; then
  chmod 555 "$DM"
  DEPLOY_REF=$c40g sh "$DEPLOY" > "$T/out40g" 2>&1; rc=$?
  chmod 755 "$DM"
  [ $rc -eq 0 ] && [ "$(head_prod)" = "$c40g" ] && grep -q '::warning::배포 기록' "$T/out40g" \
    && ok "기록 폴더에 못 씀 → 경고만, 배포는 성공" || { bad "rc=$rc"; cat "$T/out40g"; }
else
  echo "  - root라 쓰기 권한 시험은 건너뜀"
fi
c40h=$(commit backend/app.py x40h); before40=$(cat "$PF")
DEPLOY_METRICS_DIR='' DEPLOY_REF=$c40h sh "$DEPLOY" > "$T/out40h" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(cat "$PF")" = "$before40" ] && ! grep -q '배포 기록' "$T/out40h" \
  && ok "DEPLOY_METRICS_DIR='' → 기록 끔(경고도 없음)" || { bad "rc=$rc"; cat "$T/out40h"; }
[ -z "$(find "$DM" -type f ! -name 'deploy-*.prom')" ] && ok "기록 폴더에는 deploy-<앱>.prom만(.tmp 안 남음): $(cd "$DM" && echo *)" || { bad "남은 파일"; ls -la "$DM"; }

[ -z "$(git -C "$T/prod" status --porcelain)" ] && ok "모든 시험 뒤 운영 폴더 작업 트리 깨끗(기록은 .git 안)" || { bad "작업 트리가 더러움"; git -C "$T/prod" status --short; }

echo
echo "결과: 통과 $PASS, 실패 $FAILN"
[ "$FAILN" -eq 0 ]
