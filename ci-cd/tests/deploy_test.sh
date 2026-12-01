#!/bin/sh
# deploy.sh 시험: 가짜 앱 저장소(원격 bare + 운영 clone)로 docker·Windows 없이 돌려 본다.
#   (WSL 또는 리눅스) sh ci-cd/tests/deploy_test.sh
# 연결기 재시작(schtasks.exe 등)은 실제 Windows 작업을 건드리므로 DRY_RUN으로만 본다.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
DEPLOY="$HERE/deploy.sh"
T=$(mktemp -d)
trap 'kill "$HTTP_PID" 2>/dev/null; rm -rf "$T"' EXIT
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
cd "$T/dev"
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
  unset DEPLOY_REF BUSY_CMD FORCE NO_WAIT DRY_RUN WIN_HEALTH_URLS WIN_HEALTH_RESTART WAIT_MAX_MIN WAIT_INTERVAL_SEC GITHUB_STEP_SUMMARY
}
head_prod() { git -C "$T/prod" rev-parse HEAD; }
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

echo "6. 진행 중 작업 1개 → 0개가 될 때까지 기다림"
base_env; echo 2 > "$T/busy"
export BUSY_CMD="n=\$(cat $T/busy); echo \$n; [ \$n -gt 0 ] && echo \$((n-1)) > $T/busy; true" WAIT_INTERVAL_SEC=1
DEPLOY_REF=$c4 sh "$DEPLOY" > "$T/out6" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(grep -c '진행 중 작업 [0-9]*개 → 기다려요' "$T/out6")" = 2 ] && [ "$(head_prod)" = "$c4" ] \
  && ok "두 번 기다린 뒤 배포" || { bad "rc=$rc"; cat "$T/out6"; }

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

echo "11. 연결기 코드(.py, .cmd) 변경 → 연결기 재시작 계획(dry-run), .cmd는 CRLF로 받고 작업 트리 깨끗"
base_env; c7=$(commit scripts/agent.py 'agent v2'); (cd "$T/dev" && printf '@echo off\necho v2\n' > scripts/server/run_agent.cmd && git commit -qam cmd && git push -q origin main); c8=$(git -C "$T/dev" rev-parse HEAD)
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

echo
echo "결과: 통과 $PASS, 실패 $FAILN"
[ "$FAILN" -eq 0 ]
