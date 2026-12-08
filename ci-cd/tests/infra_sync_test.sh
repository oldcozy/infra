#!/bin/sh
# infra-sync.sh 시험: 가짜 저장소(원격 bare + 개발 clone + 운영 clone + 러너가 받은 clone)로 돌려 본다.
#   (WSL 또는 리눅스) sh ci-cd/tests/infra_sync_test.sh
# 실제 노트북·GitHub·Windows 명령은 쓰지 않는다. 표시·감시 파일은 모두 시험 폴더 안.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
SYNC="$HERE/infra-sync.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
# 반영 기록(그라파나 .prom)은 시험 폴더에(이 PC·노트북의 C:\ProgramData\infra-metrics를 건드리지 않게). 21에서 따로 본다
export DEPLOY_METRICS_DIR="$T/dm"; mkdir -p "$DEPLOY_METRICS_DIR"
PASS=0; FAILN=0
ok()  { PASS=$((PASS + 1)); echo "  ✓ $*"; }
bad() { FAILN=$((FAILN + 1)); echo "  ✗ $*"; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
git init -q --bare -b main "$T/origin.git"
git clone -q "$T/origin.git" "$T/dev" 2>/dev/null
cd "$T/dev" || exit 2
printf '* text=auto eol=lf\n*.cmd text eol=crlf\n' > .gitattributes
mkdir -p laptop/watchdog laptop/oci-retry ci-cd docs monitor
echo 'doc v1' > docs/a.md
printf '@echo off\r\necho watchdog v1\r\n' > laptop/watchdog/watchdog.cmd
printf '@echo off\r\necho tasks v1\r\n' > laptop/install-tasks.cmd
echo 'echo install v1' > laptop/oci-retry/install.sh
echo 'print(1)' > laptop/oci-retry/oci_retry.py
git add -A && git commit -qm init && git push -q origin main
git clone -q "$T/origin.git" "$T/prod"
git clone -q "$T/origin.git" "$T/src"      # 러너의 actions/checkout 자리(전체 기록, HEAD는 받을 커밋)

commit() { # commit <파일> <내용>  → 새 커밋 번호
  (cd "$T/dev" && mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" > "$1" && git add -A && git commit -qm "$1" && git push -q origin main)
  (cd "$T/dev" && git rev-parse HEAD)
}
# 러너가 main 끝을 받고(actions/checkout), 워크플로가 받을 커밋을 SYNC_REF로 넘긴 것처럼
src_at() { git -C "$T/src" fetch -q origin && git -C "$T/src" checkout -q --detach origin/main; export SYNC_REF=$1; }
head_prod() { git -C "$T/prod" rev-parse HEAD; }
ref_prod() { git -C "$T/prod" rev-parse --verify -q "$1^{commit}" 2>/dev/null || true; }
clean_prod() { [ -z "$(git -C "$T/prod" status --porcelain --untracked-files=no)" ]; }

base_env() {
  export PROD_DIR="$T/prod" SRC_DIR="$T/src" SYNC_BRANCH=main
  export SRC_MAIN_REF=refs/remotes/origin/main
  export LOCK_FILE="$T/sync.lock"
  export DISK_MIN_FREE_GB="$T:0"
  # 감시 파일·멈춤 표시는 시험 폴더에(이 PC의 C:\ProgramData를 건드리지 않게)
  export QUIET_FILES="$T/metrics/inside.prom $T/metrics/watchdog.prom" QUIET_FRESH_SEC=30 QUIET_SETTLE_SEC=1 QUIET_WAIT_MAX_SEC=3 QUIET_POLL_SEC=1
  unset ALLOW_ROLLBACK DRY_RUN SYNC_GIT PAUSE_FLAG REINSTALL_PATHS_REGEX LIVE_PATHS_REGEX GITHUB_STEP_SUMMARY
  rm -rf "$T/metrics"
}

echo "1. dry-run: 새 커밋이 있어도 운영 폴더에 아무것도 안 씀"
base_env; c1=$(commit docs/a.md 'doc v2'); src_at "$c1"; before=$(head_prod)
find "$T/prod/.git" -type f | sort | xargs ls -l --time-style=full-iso > "$T/git_before" 2>/dev/null
DRY_RUN=1 GITHUB_STEP_SUMMARY="$T/sum1.md" sh "$SYNC" > "$T/out1" 2>&1; rc=$?
find "$T/prod/.git" -type f | sort | xargs ls -l --time-style=full-iso > "$T/git_after" 2>/dev/null
[ $rc -eq 0 ] && ok "exit 0" || { bad "exit $rc"; cat "$T/out1"; }
[ "$(head_prod)" = "$before" ] && ok "HEAD 그대로" || bad "HEAD가 바뀜"
cmp -s "$T/git_before" "$T/git_after" && ok ".git 안 파일이 하나도 안 바뀜" || { bad ".git이 바뀜"; diff "$T/git_before" "$T/git_after" | head; }
grep -q '(dry-run) git fetch' "$T/out1" && grep -q 'docs/a.md' "$T/out1" && ok "할 일·바뀐 파일 출력" || { bad "dry-run 출력 이상"; cat "$T/out1"; }
grep -q 'DRY_RUN' "$T/sum1.md" && ok "실행 요약에 DRY_RUN" || bad "요약 없음"

echo "2. 깨끗함 → CI가 통과한 그 커밋으로 빨리 감기"
base_env; GITHUB_STEP_SUMMARY="$T/sum2.md" sh "$SYNC" > "$T/out2" 2>&1; rc=$?
[ $rc -eq 0 ] && ok "exit 0" || { bad "exit $rc"; cat "$T/out2"; }
[ "$(head_prod)" = "$c1" ] && [ "$(cat "$T/prod/docs/a.md")" = 'doc v2' ] && ok "HEAD = 받을 커밋, 파일 내용 바뀜" || bad "HEAD·파일이 다름"
[ "$(ref_prod refs/infra-deploy/prev)" = "$before" ] && ok "직전 커밋 기록(refs/infra-deploy/prev)" || bad "prev 기록이 다름"
[ -z "$(ref_prod refs/infra-deploy/incoming)" ] && ok "임시 참조 지움" || bad "incoming 참조가 남음"
[ "$(ref_prod refs/remotes/origin/main)" = "$c1" ] && ok "origin/main 표시도 같이 옮김(git status가 앞섬으로 안 나옴)" || bad "origin/main이 옛 자리"
clean_prod && ok "작업 트리 깨끗" || { bad "작업 트리가 더러움"; git -C "$T/prod" status --short; }
grep -q "$(printf %.7s "$before").*$(printf %.7s "$c1")" "$T/sum2.md" && grep -q 'docs/a.md' "$T/sum2.md" && grep -q "rollback_to.*$before" "$T/sum2.md" \
  && ok "요약: 어느 커밋에서 어느 커밋으로·바뀐 파일·되돌리는 법" || { bad "요약 이상"; cat "$T/sum2.md"; }
grep -q '다시 돌려야 하는 파일: 없음' "$T/out2" && ! grep -q '::warning::' "$T/out2" && ok "문서만 바뀜 → 알림·경고 없음, 기다림 없음" || { bad "알림 이상"; cat "$T/out2"; }

echo "2-1. 추적 안 하는 파일(노트북 전용 laptop/config.local.cmd)이 있어도 더럽다고 보지 않고, 받은 뒤에도 그대로"
base_env; git -C "$T/prod" reset -q --hard "$before"; printf 'set X=1\r\n' > "$T/prod/laptop/config.local.cmd"
sh "$SYNC" > "$T/out2b" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c1" ] && grep -q 'set X=1' "$T/prod/laptop/config.local.cmd" && ok "받음, 로컬 설정 파일 그대로" || { bad "rc=$rc"; cat "$T/out2b"; }
grep -q 'by=infra-sync' "$SYNC" && ok "멈춤 표시 안에 누가 세웠는지 적음" || bad "멈춤 표시 내용 없음"

echo "3. 같은 커밋 다시 → 아무것도 안 함"
base_env; sh "$SYNC" > "$T/out3" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q '새 커밋 없음' "$T/out3" && [ "$(head_prod)" = "$c1" ] && ok "exit 0, 그대로" || { bad "rc=$rc"; cat "$T/out3"; }

echo "4. 받을 커밋이 없는 번호·번호 꼴이 아님 → 실패 / main 끝이 더 새것이어도 넘겨받은 커밋까지만"
base_env; c2=$(commit docs/a.md 'doc v3'); commit docs/b.md 'b v1' >/dev/null; src_at "$c2"
SYNC_REF=0123456789abcdef0123456789abcdef01234567 sh "$SYNC" > "$T/out4" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$c1" ] && grep -q '::error::받을 커밋.*못 찾았어요' "$T/out4" && ok "없는 커밋: exit $rc, 그대로" || { bad "rc=$rc"; cat "$T/out4"; }
SYNC_REF='--upload-pack=x' sh "$SYNC" > "$T/out4b" 2>&1; rc=$?
[ $rc -eq 2 ] && [ "$(head_prod)" = "$c1" ] && ok "번호 꼴이 아님(main 같은 이름·옵션 꼴): exit 2" || { bad "rc=$rc"; cat "$T/out4b"; }
sh "$SYNC" > "$T/out4c" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c2" ] && [ ! -e "$T/prod/docs/b.md" ] && ok "CI가 통과한 커밋까지만 받음(그 뒤 커밋은 자기 CI 뒤에)" || { bad "rc=$rc"; cat "$T/out4c"; }
git -C "$T/prod" reset -q --hard "$c1"; SYNC_REF=$(printf %.9s "$c2") sh "$SYNC" > "$T/out4d" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c2" ] && ok "짧은 번호(9자)도 됨" || { bad "rc=$rc"; cat "$T/out4d"; }

echo "5. 옛 커밋이 늦게 옴(되돌리기 허락 없음) → 아무것도 안 함"
base_env; src_at "$c1"       # 운영 = c2, 받을 것 = c1
sh "$SYNC" > "$T/out5" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c2" ] && grep -q '더 새 커밋' "$T/out5" && ok "exit 0, 새 커밋 그대로" || { bad "rc=$rc"; cat "$T/out5"; }

echo "6. 작업 트리가 더러움 → 아무것도 안 하고 실패"
base_env; c3=$(commit docs/a.md 'doc v4'); src_at "$c3"; echo local >> "$T/prod/docs/a.md"
sh "$SYNC" > "$T/out6" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$c2" ] && grep -q '커밋 안 된 변경' "$T/out6" && ok "exit $rc, HEAD 그대로" || { bad "rc=$rc"; cat "$T/out6"; }
grep -q '^local$' "$T/prod/docs/a.md" && ok "고친 내용도 그대로(지우지 않음)" || bad "고친 내용이 사라짐"
git -C "$T/prod" checkout -q -- docs/a.md

echo "7. 노트북에만 있는 커밋(빨리 감기 불가) → 실패"
base_env
(cd "$T/prod" && echo x > local-only.txt && git add local-only.txt && git commit -qm local)
lc=$(head_prod)
sh "$SYNC" > "$T/out7" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$lc" ] && grep -q '빨리 감기 불가' "$T/out7" && ok "exit $rc, 그대로" || { bad "rc=$rc"; cat "$T/out7"; }
git -C "$T/prod" reset -q --hard "$c2"

echo "8. 커밋 안 된(추적 안 하는) 파일이 받을 파일과 겹침 → git이 멈춤, 그대로"
base_env; c4=$(commit docs/new.md 'new'); src_at "$c4"; echo mine > "$T/prod/docs/new.md"
sh "$SYNC" > "$T/out8" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$c2" ] && [ "$(cat "$T/prod/docs/new.md")" = mine ] && ok "exit $rc, HEAD·파일 그대로" || { bad "rc=$rc"; cat "$T/out8"; }
rm -f "$T/prod/docs/new.md"; git -C "$T/prod" update-ref -d refs/infra-deploy/incoming 2>/dev/null

echo "9. 다시 돌려야 하는 파일이 바뀜 → 받고, 알리기만(돌리지 않음)"
base_env; commit laptop/install-tasks.cmd 'echo tasks v2' >/dev/null; c5=$(commit laptop/oci-retry/install.sh 'echo install v2 > /dev/null; touch RAN'); src_at "$c5"
GITHUB_STEP_SUMMARY="$T/sum9.md" sh "$SYNC" > "$T/out9" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c5" ] && ok "exit 0, 받음" || { bad "rc=$rc"; cat "$T/out9"; }
[ "$(grep -c '::warning::사용자가 노트북에서 다시 돌려야 하는 파일이 바뀜' "$T/out9")" = 2 ] && ok "경고 2개(install-tasks.cmd, oci-retry/install.sh)" || { bad "경고 수 이상"; cat "$T/out9"; }
grep -q 'install-tasks.cmd' "$T/sum9.md" && grep -q 'wsl -d Ubuntu -u root.*install.sh' "$T/sum9.md" && ok "요약에 파일과 다시 돌릴 명령" || { bad "요약 이상"; cat "$T/sum9.md"; }
[ ! -e "$T/prod/RAN" ] && [ ! -e "$T/src/RAN" ] && ok "설치 스크립트를 돌리지 않음" || bad "설치 스크립트가 돌았음"
[ "$(od -c "$T/prod/laptop/install-tasks.cmd" | grep -c '\\r')" -ge 1 ] && clean_prod && ok ".cmd는 CRLF로 받아지고 작업 트리 깨끗" || { bad ".cmd 줄바꿈·작업 트리 이상"; git -C "$T/prod" status --short; }

echo "10. 1분마다 도는 .cmd가 바뀜: 감시 파일이 방금 쓰임 → 바로 받음, 멈춤 표시는 세웠다 지움"
base_env; c6=$(commit laptop/watchdog/watchdog.cmd 'echo watchdog v2'); src_at "$c6"
mkdir -p "$T/metrics"; touch "$T/metrics/inside.prom" "$T/metrics/watchdog.prom"
PAUSE_FLAG="$T/pause/paused" sh "$SYNC" > "$T/out10" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c6" ] && grep -q '한 회차가 방금 끝남 → 1초 뒤' "$T/out10" && ok "회차가 끝난 직후(뒤따르는 스크립트용으로 잠깐 쉰 뒤) 받음" || { bad "rc=$rc"; cat "$T/out10"; }
grep -q '멈춤 표시 세움' "$T/out10" && grep -q '멈춤 표시 지움' "$T/out10" && [ ! -e "$T/pause/paused" ] && ok "멈춤 표시 세움 → 지움" || { bad "멈춤 표시 이상"; cat "$T/out10"; }

echo "11. .cmd가 바뀜: 감시가 도는 중(파일이 오래됨) → 회차가 끝나길 기다렸다 받음(그동안 멈춤 표시 있음)"
base_env; c7=$(commit laptop/watchdog/watchdog.cmd 'echo watchdog v3'); src_at "$c7"
mkdir -p "$T/metrics"; touch -d '2 minutes ago' "$T/metrics/inside.prom" "$T/metrics/watchdog.prom"
rm -f "$T/seen_pause" "$T/seen_head"
( sleep 2; [ -e "$T/pause/paused" ] && echo yes > "$T/seen_pause"; git -C "$T/prod" rev-parse HEAD > "$T/seen_head"
  touch "$T/metrics/inside.prom" "$T/metrics/watchdog.prom" ) &
PAUSE_FLAG="$T/pause/paused" QUIET_WAIT_MAX_SEC=20 sh "$SYNC" > "$T/out11" 2>&1; rc=$?
wait
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c7" ] && grep -q '끝나길 기다려요' "$T/out11" && grep -q '한 회차가 방금 끝남' "$T/out11" && ! grep -q '::warning::' "$T/out11" \
  && ok "기다렸다 받음(경고 없음)" || { bad "rc=$rc"; cat "$T/out11"; }
[ -f "$T/seen_pause" ] && [ "$(cat "$T/seen_head")" = "$c6" ] && ok "기다리는 동안: 멈춤 표시 있음, 아직 안 받음" || bad "기다리는 동안 상태 이상"
[ ! -e "$T/pause/paused" ] && ok "끝난 뒤 멈춤 표시 없음" || bad "멈춤 표시가 남음"

echo "12. .cmd가 바뀜: 감시 파일이 끝내 안 바뀜(감시 꺼짐) → 경고하고 받음. 사용자가 세운 멈춤 표시는 그대로"
base_env; c8=$(commit laptop/watchdog/watchdog.cmd 'echo watchdog v4'); src_at "$c8"
mkdir -p "$T/metrics" "$T/pause"; touch -d '10 minutes ago' "$T/metrics/watchdog.prom"; echo user > "$T/pause/paused"
PAUSE_FLAG="$T/pause/paused" QUIET_WAIT_MAX_SEC=2 sh "$SYNC" > "$T/out12" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c8" ] && grep -q '::warning::감시 스크립트가 2초 동안' "$T/out12" && ok "경고 후 받음" || { bad "rc=$rc"; cat "$T/out12"; }
[ "$(cat "$T/pause/paused" 2>/dev/null)" = user ] && ok "이미 있던 멈춤 표시는 지우지 않음" || bad "사용자의 멈춤 표시를 건드림"
rm -rf "$T/pause"

echo "13. .cmd가 아닌 것만 바뀜(.py) → 멈춤 표시·기다림 없음"
base_env; c9=$(commit laptop/oci-retry/oci_retry.py 'print(2)'); src_at "$c9"
mkdir -p "$T/metrics"; touch -d '10 minutes ago' "$T/metrics/watchdog.prom"
PAUSE_FLAG="$T/pause/paused" sh "$SYNC" > "$T/out13" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c9" ] && ! grep -q '멈춤 표시\|기다려요' "$T/out13" && [ ! -e "$T/pause" ] && ok "바로 받음" || { bad "rc=$rc"; cat "$T/out13"; }

echo "14. 되돌리기(rollback_to): 옛 커밋으로, 직전 커밋 기록, 다시 돌릴 파일 알림"
base_env; src_at "$c4"     # c4 → c5(install 둘) → c6·c7·c8(watchdog.cmd) → c9. c4로 되돌린다
mkdir -p "$T/metrics"; touch "$T/metrics/inside.prom" "$T/metrics/watchdog.prom"
ALLOW_ROLLBACK=1 DRY_RUN=1 sh "$SYNC" > "$T/out14a" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c9" ] && grep -q '(dry-run) git reset --keep' "$T/out14a" && ok "dry-run: 그대로, 할 일만" || { bad "rc=$rc"; cat "$T/out14a"; }
ALLOW_ROLLBACK=1 GITHUB_STEP_SUMMARY="$T/sum14.md" sh "$SYNC" > "$T/out14" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c4" ] && ok "exit 0, HEAD = 되돌릴 커밋" || { bad "rc=$rc"; cat "$T/out14"; }
[ "$(git -C "$T/prod" symbolic-ref --short HEAD)" = main ] && clean_prod && ok "main 브랜치 그대로, 작업 트리 깨끗" || bad "브랜치·작업 트리 이상"
grep -q 'tasks v1' "$T/prod/laptop/install-tasks.cmd" && grep -q 'watchdog v1' "$T/prod/laptop/watchdog/watchdog.cmd" && ok "파일이 옛 내용으로" || bad "파일 내용이 안 돌아감"
[ "$(ref_prod refs/infra-deploy/prev)" = "$c9" ] && ok "직전 커밋 기록 = 되돌리기 전 커밋" || bad "prev 기록이 다름"
[ "$(grep -c '::warning::사용자가 노트북에서 다시 돌려야 하는 파일이 바뀜' "$T/out14")" = 2 ] && grep -q '되돌리기' "$T/sum14.md" && ok "되돌릴 때도 다시 돌릴 파일 알림" || { bad "알림 이상"; cat "$T/out14"; }
[ "$(ref_prod refs/remotes/origin/main)" = "$c9" ] && ok "origin/main 표시는 그대로" || bad "origin/main을 옮겼음"

echo "15. 되돌린 뒤 다음 push(새 커밋) → 다시 빨리 감기"
base_env; c10=$(commit docs/a.md 'doc v5'); src_at "$c10"
mkdir -p "$T/metrics"; touch "$T/metrics/inside.prom" "$T/metrics/watchdog.prom"
sh "$SYNC" > "$T/out15" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c10" ] && clean_prod && ok "exit 0, 새 커밋" || { bad "rc=$rc"; cat "$T/out15"; }

echo "16. main에 없는 커밋(다른 브랜치) → 실패"
base_env
(cd "$T/dev" && git checkout -q -b side && echo s > docs/side.md && git add -A && git commit -qm side && git push -q origin side && git checkout -q main)
src_at "$(git -C "$T/dev" rev-parse side)"
sh "$SYNC" > "$T/out16" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$c10" ] && grep -q 'main(.*)에 없어요' "$T/out16" && ok "exit $rc, 그대로" || { bad "rc=$rc"; cat "$T/out16"; }

echo "17. 디스크 여유 모자람 → 아무것도 안 바꾸고 실패"
base_env; c11=$(commit docs/a.md 'doc v6'); src_at "$c11"
DISK_MIN_FREE_GB="$T:99999999" sh "$SYNC" > "$T/out17" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$c10" ] && grep -q '디스크 여유가 모자라요' "$T/out17" && ok "exit $rc, 그대로" || { bad "rc=$rc"; cat "$T/out17"; }

echo "18. 운영 폴더가 main이 아님 → 실패"
base_env; git -C "$T/prod" checkout -q -b other
sh "$SYNC" > "$T/out18" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$c10" ] && grep -q 'main 브랜치가 아니에요' "$T/out18" && ok "exit $rc, 그대로" || { bad "rc=$rc"; cat "$T/out18"; }
git -C "$T/prod" checkout -q main; git -C "$T/prod" branch -q -D other

echo "19. 얕게 받은 저장소·없는 운영 폴더 → 실패"
base_env; git clone -q --depth 1 "file://$T/origin.git" "$T/shallow"
SRC_DIR="$T/shallow" SRC_MAIN_REF='' SYNC_REF=HEAD sh "$SYNC" > "$T/out19" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(head_prod)" = "$c10" ] && grep -q 'fetch-depth: 0' "$T/out19" && ok "얕은 저장소: exit $rc" || { bad "rc=$rc"; cat "$T/out19"; }
PROD_DIR="$T/nope" sh "$SYNC" > "$T/out19b" 2>&1; rc=$?
[ $rc -eq 2 ] && ok "없는 운영 폴더: exit 2" || { bad "rc=$rc"; cat "$T/out19b"; }

echo "20. 받는 중 취소(TERM) → 멈춤 표시 지움, 운영 폴더 그대로"
base_env; c12=$(commit laptop/watchdog/watchdog.cmd 'echo watchdog v5'); src_at "$c12"
mkdir -p "$T/metrics"; touch -d '10 minutes ago' "$T/metrics/watchdog.prom"
PAUSE_FLAG="$T/pause/paused" QUIET_WAIT_MAX_SEC=60 sh "$SYNC" > "$T/out20" 2>&1 &
pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -e "$T/pause/paused" ] && break; sleep 0.5; done
[ -e "$T/pause/paused" ] && ok "기다리는 동안 멈춤 표시 있음" || { bad "멈춤 표시가 안 생김"; cat "$T/out20"; }
kill -TERM "$pid" 2>/dev/null; wait "$pid"; rc=$?
[ $rc -ne 0 ] && [ ! -e "$T/pause/paused" ] && [ "$(head_prod)" = "$c10" ] && ok "취소: exit $rc, 표시 지움, HEAD 그대로" || { bad "rc=$rc"; cat "$T/out20"; }
echo "21. 반영 기록(그라파나 deploy-infra.prom): 취소·성공·건너뜀·실패·dry-run·폴더 없음"
PF="$DEPLOY_METRICS_DIR/deploy-infra.prom"
m() { awk -v p="$1" 'index($0, p " ") == 1 { print substr($0, length(p) + 2); exit }' "$PF" 2>/dev/null; }
L='app="infra"'
[ "$(m "infra_deploy_last_success{$L}")" = 0 ] && [ "$(m "infra_deploy_last_changed{$L}")" = 0 ] && [ "$(m "infra_deploy_info{$L,commit=\"$(printf %.7s "$c10")\"}")" = 1 ] \
  && ok "20의 취소 → failure, changed 0(바꾸기 전), 커밋은 그대로 $(printf %.7s "$c10")" || { bad "취소 기록 이상"; cat "$PF"; }
base_env; rm -f "$PF"; src_at "$c12"
LIVE_PATHS_REGEX='' sh "$SYNC" > "$T/out21a" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c12" ] && [ "$(m "infra_deploy_last_success{$L}")" = 1 ] && [ "$(m "infra_deploy_last_changed{$L}")" = 1 ] \
  && [ "$(m "infra_deploy_total{$L,result=\"success\"}")" = 1 ] && [ "$(m "infra_deploy_info{$L,commit=\"$(printf %.7s "$c12")\"}")" = 1 ] \
  && [ -n "$(m "infra_deploy_last_success_timestamp_seconds{$L}")" ] && ! grep -q '^# HELP' "$PF" && [ ! -e "$PF.tmp" ] \
  && ok "성공 → success 1, changed 1, 커밋 $(printf %.7s "$c12")" || { bad "rc=$rc"; cat "$T/out21a"; cat "$PF"; }
sh "$SYNC" > "$T/out21b" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(m "infra_deploy_last_success{$L}")" = 1 ] && [ "$(m "infra_deploy_last_changed{$L}")" = 0 ] \
  && [ "$(m "infra_deploy_total{$L,result=\"skipped\"}")" = 1 ] && [ "$(m "infra_deploy_total{$L,result=\"success\"}")" = 1 ] \
  && ok "같은 커밋 다시 → skipped" || { bad "rc=$rc"; cat "$T/out21b"; cat "$PF"; }
c13=$(commit docs/a.md 'doc v7'); src_at "$c13"; echo local >> "$T/prod/docs/a.md"
sh "$SYNC" > "$T/out21c" 2>&1; rc=$?
[ $rc -ne 0 ] && [ "$(m "infra_deploy_last_success{$L}")" = 0 ] && [ "$(m "infra_deploy_last_changed{$L}")" = 0 ] \
  && [ "$(m "infra_deploy_total{$L,result=\"failure\"}")" = 1 ] && [ "$(m "infra_deploy_total{$L,result=\"success\"}")" = 1 ] \
  && ok "실패(작업 트리 더러움) → failure, 누적은 이어서" || { bad "rc=$rc"; cat "$T/out21c"; cat "$PF"; }
git -C "$T/prod" checkout -q -- docs/a.md; before21=$(cat "$PF")
DRY_RUN=1 sh "$SYNC" > "$T/out21d" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(cat "$PF")" = "$before21" ] && grep -q '(dry-run) 배포 기록' "$T/out21d" && ok "dry-run → 기록 안 씀" || { bad "rc=$rc"; cat "$T/out21d"; }
DEPLOY_METRICS_DIR="$T/no-such-dir" sh "$SYNC" > "$T/out21e" 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(head_prod)" = "$c13" ] && grep -q '::warning::배포 기록 폴더가 없거나 못 써요' "$T/out21e" \
  && ok "기록 폴더 없음 → 경고만, 받기는 성공" || { bad "rc=$rc"; cat "$T/out21e"; }
clean_prod && [ -f "$T/prod/laptop/config.local.cmd" ] && ok "모든 시험 뒤 운영 폴더 작업 트리 깨끗, 로컬 설정 파일 남아 있음" || { bad "작업 트리가 더러움"; git -C "$T/prod" status --short; }

echo
echo "결과: 통과 $PASS, 실패 $FAILN"
[ "$FAILN" -eq 0 ]
