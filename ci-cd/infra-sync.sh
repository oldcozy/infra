#!/bin/sh
# infra 저장소를 서버 노트북 운영 폴더(D:\prod\infra)에 받아 오기 (WSL 우분투 sh, GitHub 자체 러너 infra-laptop이 실행).
# 지금까지 사용자가 노트북에서 손으로 하던 `git pull`을 대신한다. 파일을 받아 오는 것까지만 한다:
# 설치·작업 스케줄러·systemd 유닛은 건드리지 않고, 그런 파일이 바뀌면 "다시 돌려 주세요"라고 알리기만 한다.
#
#   SYNC_REF=<커밋> sh ci-cd/infra-sync.sh   PROD_DIR를 그 커밋으로 맞춘다(SRC_DIR = 러너가 받은 저장소에 있는 커밋)
#   DRY_RUN=1 sh ci-cd/infra-sync.sh       운영 폴더는 읽기만 하고(아무것도 안 씀) 무엇을 할지만 찍는다
#
# 받는 방법(비밀값 없음): 러너가 actions/checkout으로 받은 폴더(SRC_DIR, 전체 기록)가 있고, 운영 폴더가
#   **그 로컬 폴더에서** fetch한 뒤 빨리 감기(merge --ff-only)한다. 운영 폴더의 origin(GitHub)에는 접속하지 않는다
#   (infra는 비공개라 WSL git에는 자격 증명이 없다. Windows git의 로그인은 러너 서비스에서 못 쓸 수 있다).
#
# 순서: 설정 확인 → 운영 폴더가 깨끗한지·브랜치 → 지금 커밋과 받을 커밋의 관계 → 바뀐 파일 → 디스크 여유
#       → (1분마다 도는 .cmd가 바뀌면) 멈춤 표시·한 회차 끝나길 기다림 → 받기 → 요약(다시 돌릴 파일·되돌리는 법)
#
# 설정(환경 변수)
#   PROD_DIR             노트북 운영 폴더 WSL 경로. 기본 /mnt/d/prod/infra
#   SRC_DIR              러너가 받은 저장소(전체 기록, fetch-depth: 0). 기본: 이 파일의 위 폴더.
#                        러너는 늘 main 끝을 받는다(이 스크립트도 main 끝의 것). 받을 커밋은 그 기록 안에서 고른다
#   SYNC_REF             받을 커밋 번호(16진수 7~40자). 워크플로가 CI가 통과한 커밋(head_sha)이나 rollback_to를 넘긴다.
#                        비면 SRC_DIR의 HEAD
#   SYNC_BRANCH          운영 폴더가 있어야 하는 브랜치. 기본 main (다른 브랜치·떨어진 HEAD면 실패)
#   SRC_MAIN_REF         있으면 받을 커밋이 SRC_DIR의 이 참조(예: refs/remotes/origin/main)에 들어 있어야 한다
#                        (손으로 돌릴 때 main에 없는 커밋으로 맞추지 않게). 비면 확인 안 함
#   ALLOW_ROLLBACK       1이면 받을 커밋이 지금보다 옛 것일 때 그 커밋으로 되돌린다(git reset --keep).
#                        기본 0: 옛 커밋이 오면 아무것도 안 한다(늦게 끝난 옛 CI가 새 것을 되돌리지 않게)
#   DRY_RUN              1이면 운영 폴더에 아무것도 쓰지 않는다
#   SYNC_GIT             운영 폴더를 만질 git. 기본 git(WSL). 운영 폴더가 WSL git에서 전부 바뀐 것처럼 보이면 git.exe
#                        (이때 SRC_DIR는 wslpath -w로 바꿔 넘긴다. 실제 노트북에서 확인한 적 없음)
#   DISK_MIN_FREE_GB     "경로:GB" 목록(deploy.sh와 같은 형식). 모자라면 아무것도 바꾸지 않고 실패.
#                        기본 "/mnt/c:2 /mnt/d:2": 받는 양은 몇 MB뿐이라 앱 배포(10·20GB)보다 낮게 둔다.
#                        거의 찬 디스크에 git이 쓰다 멈추는 것만 막는다. 없는 경로는 건너뛴다. 빈 값이면 확인 안 함
#   REINSTALL_PATHS_REGEX 바뀌면 사용자가 노트북에서 다시 돌려야 하는 파일(grep -E). 알리기만 한다.
#                        기본 ^laptop/(install-tasks\.cmd|install-exporter\.cmd|oci-retry/install\.sh)$
#   LIVE_PATHS_REGEX     작업 스케줄러가 1분마다 돌리는 배치 파일. cmd는 배치 파일을 줄마다 다시 읽어서, 도는 중에
#                        파일이 바뀌면 그 회차가 이상하게 돈다. 이 정규식에 맞는 파일이 바뀔 때만 아래 둘을 한다.
#                        기본 ^laptop/.*\.(cmd|bat)$  (.ps1·.py·작은 .sh는 시작할 때 통째로 읽어서 해당 없음)
#   PAUSE_FLAG           watchdog 멈춤 표시 파일(노트북: /mnt/c/ProgramData/infra-deploy/watchdog.pause. 있는 동안 watchdog.cmd는
#                        아무것도 하지 않는다). 받기 전에 세우고(안에 누가·왜·언제) 끝나면(실패·취소도) 지운다.
#                        이미 있으면(사용자가 손으로 세운 것) 그대로 두고 지우지도 않는다. 기본 빈 값 = 건너뜀
#   QUIET_FILES          감시 스크립트가 **한 회차 끝에** 새로 쓰는 파일들(빈칸으로 나눔). 기본
#                        /mnt/c/ProgramData/infra-metrics/inside.prom /mnt/c/ProgramData/infra-metrics/watchdog.prom
#                        있는 파일이 모두 "방금(QUIET_FRESH_SEC 안) 쓰였을 때" 받는다 = 이번 회차가 막 끝났고 다음 회차까지
#                        시간이 남은 때. 없는 파일은 건너뛴다(전부 없으면 기다리지 않음). 빈 값이면 기다리지 않음
#   QUIET_FRESH_SEC      기본 20
#   QUIET_SETTLE_SEC     그 순간을 본 뒤 받기 전에 더 쉬는 초. 기본 10. watchdog.cmd는 watchdog.prom을 쓴 **뒤에**
#                        host-check.cmd를 부르므로(몇 초) 그것까지 끝나게 둔다. 20+10초라 다음 회차까지 30초쯤 남는다
#   QUIET_WAIT_MAX_SEC   그 순간을 기다릴 최대 초. 기본 150. 넘으면 경고하고 그대로 받는다
#                        (감시 작업이 꺼져 있으면 파일이 안 바뀐다. 그때는 겹칠 일도 없다)
#   QUIET_POLL_SEC       기본 2
#   DEPLOY_METRICS_DIR   반영 결과를 남길 windows_exporter textfile 폴더(deploy.sh와 같음). 기본 /mnt/c/ProgramData/infra-metrics.
#                        빈 값이면 안 남김. 끝날 때(성공·건너뜀·실패·취소) deploy-infra.prom(app="infra")에 남긴다.
#                        지표는 deploy-metrics.sh 머리말. 못 남겨도 경고만. DRY_RUN은 안 남김.
#                        skipped = 이미 반영됨이거나 받을 커밋이 더 옛 것이라 아무것도 안 바꿈
#   LOCK_FILE            이 스크립트끼리 겹치지 않게. 기본 /tmp/oldcozy-infra-sync.lock
#                        앱 배포 잠금(/tmp/oldcozy-laptop-deploy.lock)은 일부러 안 쓴다: 앱 배포는 자기 러너 폴더에 받은
#                        infra 사본을 쓰고 D:\prod\infra는 읽지 않아 겹쳐도 탈이 없다. 같이 쓰면 이 몇 초짜리 일이
#                        써봄 빌드(최대 2시간) 뒤에 줄을 선다
#
# 남기는 것(운영 저장소 .git 안, 작업 트리는 안 더럽힘)
#   refs/infra-deploy/prev   이번에 바꾸기 직전 커밋. 노트북에서 한 줄로 되돌리기:
#                            wsl -d Ubuntu --cd /mnt/d/prod/infra --exec git reset --keep refs/infra-deploy/prev
#
# 지킬 것: 작업 트리에 커밋 안 된 변경이 있으면 아무것도 하지 않고 실패. 빨리 감기가 안 되면(노트북에만 있는 커밋) 실패.
#          비밀값을 찍지 않는다(찍는 것은 커밋·파일 이름뿐). 설치·schtasks·systemctl은 하지 않는다.

set -eu
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

PROD_DIR=${PROD_DIR:-/mnt/d/prod/infra}
SRC_DIR=${SRC_DIR:-$(cd "$SCRIPT_DIR/.." && pwd)}
SYNC_REF=${SYNC_REF:-HEAD}
SYNC_BRANCH=${SYNC_BRANCH:-main}
SRC_MAIN_REF=${SRC_MAIN_REF:-}
ALLOW_ROLLBACK=${ALLOW_ROLLBACK:-0}
DRY_RUN=${DRY_RUN:-0}
SYNC_GIT=${SYNC_GIT:-git}
DISK_MIN_FREE_GB=${DISK_MIN_FREE_GB-/mnt/c:2 /mnt/d:2}
# 정해 주지 않았을 때만 기본값(빈 값으로 주면 그 기능을 끔)
[ -n "${REINSTALL_PATHS_REGEX+x}" ] || REINSTALL_PATHS_REGEX='^laptop/(install-tasks\.cmd|install-exporter\.cmd|oci-retry/install\.sh)$'
[ -n "${LIVE_PATHS_REGEX+x}" ] || LIVE_PATHS_REGEX='^laptop/.*\.(cmd|bat)$'
PAUSE_FLAG=${PAUSE_FLAG:-}
QUIET_FILES=${QUIET_FILES-/mnt/c/ProgramData/infra-metrics/inside.prom /mnt/c/ProgramData/infra-metrics/watchdog.prom}
QUIET_FRESH_SEC=${QUIET_FRESH_SEC:-20}
QUIET_SETTLE_SEC=${QUIET_SETTLE_SEC:-10}
QUIET_WAIT_MAX_SEC=${QUIET_WAIT_MAX_SEC:-150}
QUIET_POLL_SEC=${QUIET_POLL_SEC:-2}
LOCK_FILE=${LOCK_FILE:-/tmp/oldcozy-infra-sync.lock}
PREV_REF=refs/infra-deploy/prev
IN_REF=refs/infra-deploy/incoming
OUT_REF=refs/infra-sync/target      # 받은 저장소 쪽 임시 이름(커밋 번호만으로는 fetch가 안 되는 git이 있어서)

# ---------- 도우미 ----------
say()  { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
warn() { printf '::warning::%s\n' "$*"; WARNINGS=$((WARNINGS + 1)); }
fail() { printf '::error::%s\n' "$*"; exit 1; }
WARNINGS=0
is_dry() { [ "$DRY_RUN" = 1 ]; }
short() { printf %.7s "$1"; }
# 운영 폴더 git(폴더 안에서 실행: git.exe도 되게). 읽기만 할 때 색인을 다시 쓰지 않게 GIT_OPTIONAL_LOCKS=0
pg() { ( cd "$PROD_DIR" && GIT_OPTIONAL_LOCKS=0 "$SYNC_GIT" "$@" ); }
# 받은 저장소 git(늘 WSL git)
sg() { git -C "$SRC_DIR" "$@"; }

for spec in $DISK_MIN_FREE_GB; do
  case "$spec" in
    /*:*) case "${spec##*:}" in ''|*[!0-9]*) echo "DISK_MIN_FREE_GB는 '경로:GB(숫자)' 목록: $spec" >&2; exit 2 ;; esac ;;
    *) echo "DISK_MIN_FREE_GB는 '경로:GB(숫자)' 목록: $spec" >&2; exit 2 ;;
  esac
done
v=""
for k in QUIET_FRESH_SEC QUIET_SETTLE_SEC QUIET_WAIT_MAX_SEC QUIET_POLL_SEC; do
  eval "v=\${$k}"
  case "$v" in ''|*[!0-9]*) echo "$k 는 숫자: $v" >&2; exit 2 ;; esac
done
[ -d "$PROD_DIR" ] || { echo "운영 폴더가 없어요: $PROD_DIR (처음 한 번은 사용자가 git clone)" >&2; exit 2; }
[ -d "$SRC_DIR" ] || { echo "받은 저장소 폴더가 없어요: $SRC_DIR" >&2; exit 2; }
case "$SYNC_REF" in
  HEAD) ;;
  *[!0-9a-fA-F]*|?|??|???|????|?????|??????) echo "SYNC_REF는 커밋 번호(16진수 7~40자)만: $SYNC_REF" >&2; exit 2 ;;
esac
[ "${#SYNC_REF}" -le 40 ] || { echo "SYNC_REF는 커밋 번호(16진수 7~40자)만: $SYNC_REF" >&2; exit 2; }

# 멈춤 표시: 세우기·지우기(끝·실패·취소 모두). 이미 있던 것은 건드리지 않는다
PAUSE_MADE=0
pause_on() {
  [ -n "$PAUSE_FLAG" ] || return 0
  if [ -e "$PAUSE_FLAG" ]; then
    say "멈춤 표시가 이미 있어요($PAUSE_FLAG) → 사용자가 세운 것으로 보고 그대로 둬요(끝나도 지우지 않음)"
    return 0
  fi
  if mkdir -p "$(dirname "$PAUSE_FLAG")" 2>/dev/null \
     && printf 'by=infra-sync (GitHub Actions Deploy가 git으로 받는 동안만 세움. 끝나면 스스로 지움)\nstarted=%s\npid=%s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$$" > "$PAUSE_FLAG" 2>/dev/null; then
    PAUSE_MADE=1
    say "멈춤 표시 세움: $PAUSE_FLAG"
  else
    warn "멈춤 표시를 못 세웠어요($PAUSE_FLAG). 그대로 진행해요(한 회차 끝나길 기다리는 것은 그대로 함)."
  fi
}
pause_off() {
  if [ "$PAUSE_MADE" = 1 ]; then
    rm -f "$PAUSE_FLAG" 2>/dev/null || true
    PAUSE_MADE=0
    say "멈춤 표시 지움"
  fi
}
# 배포 기록(그라파나, app="infra"). 파일이 없으면 기록만 안 함
METRICS_CHANGED=0
if [ -f "$SCRIPT_DIR/deploy-metrics.sh" ]; then
  # shellcheck source=ci-cd/deploy-metrics.sh
  . "$SCRIPT_DIR/deploy-metrics.sh"
else
  metrics_begin() { :; }; metrics_finish() { :; }
fi
head_for_metrics() { pg rev-parse -q --verify HEAD 2>/dev/null | tr -d '\r' || true; }
on_exit() { rc=$?; pause_off; metrics_finish "$rc" "$(head_for_metrics)" || true; exit "$rc"; }
trap on_exit EXIT
# dash는 신호로 끝날 때 EXIT trap을 안 부른다 → 신호를 exit로 바꿔 on_exit가 돌게(GitHub 취소 = INT/TERM)
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
metrics_begin infra

# 요약(실행 기록 + GitHub 실행 요약). summary <제목 옆 한 줄> — 나머지는 전역 변수로
write_summary() {
  [ -n "${GITHUB_STEP_SUMMARY:-}" ] || return 0
  {
    echo "### infra 노트북 반영"
    echo "- $1"
    if [ -n "$changed" ]; then
      echo "- 바뀐 파일 ${n_changed}개"
      echo
      echo '<details><summary>파일 목록</summary>'
      echo
      printf '%s\n' "$changed" | head -100 | sed 's/^/- `/; s/$/`/'
      [ "$n_changed" -le 100 ] || echo "- … (모두 ${n_changed}개)"
      echo
      echo '</details>'
      echo
    fi
    if [ -n "$reinstall" ]; then
      echo "- ⚠️ **사용자가 노트북에서 다시 돌려야 하는 파일이 바뀜**(자동으로 돌리지 않아요):"
      printf '%s\n' "$reinstall" | while IFS= read -r f; do echo "  - \`$f\` → $(hint "$f")"; done
    fi
    [ -z "$monitor_changed" ] || echo "- 참고: \`monitor/\`가 바뀜. OCI 감시 서버에는 자동으로 반영되지 않아요(\`monitor/SETUP.md\`)."
    if [ -n "${2:-}" ]; then
      echo "- 되돌리기: Actions → Deploy → Run workflow → \`rollback_to\`에 \`$2\`"
      echo "  (노트북에서 급할 때: \`wsl -d Ubuntu --cd $PROD_DIR --exec git reset --keep $PREV_REF\`)"
    fi
  } >> "$GITHUB_STEP_SUMMARY"
}
# 다시 돌릴 파일마다 붙여 넣을 명령(노트북 cmd)
hint() {
  case "$1" in
    laptop/install-tasks.cmd)     echo '보통 cmd: `D:\prod\infra\laptop\install-tasks.cmd`' ;;
    laptop/install-exporter.cmd)  echo '관리자 cmd: `D:\prod\infra\laptop\install-exporter.cmd`' ;;
    laptop/oci-retry/install.sh)  echo 'cmd: `wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/oci-retry/install.sh`' ;;
    *) echo '그 파일 머리말·README의 명령으로 다시 돌려 주세요' ;;
  esac
}
changed=""; n_changed=0; reinstall=""; monitor_changed=""

# ---------- 0. 받을 커밋 ----------
sg rev-parse --git-dir >/dev/null 2>&1 || fail "받은 저장소가 git 저장소가 아니에요: $SRC_DIR"
target=$(sg rev-parse --verify -q "$SYNC_REF^{commit}")   || fail "받을 커밋 $SYNC_REF 을 받은 저장소에서 못 찾았어요(없는 커밋이거나 번호가 여러 커밋에 맞음). 아무것도 하지 않았어요."
if [ "$(sg rev-parse --is-shallow-repository 2>/dev/null || echo false)" = true ]; then
  fail "받은 저장소가 얕게(shallow) 받아져 있어요. 워크플로의 checkout에 fetch-depth: 0이 있어야 해요."
fi
if [ -n "$SRC_MAIN_REF" ]; then
  main_tip=$(sg rev-parse --verify -q "$SRC_MAIN_REF^{commit}") || fail "받은 저장소에 $SRC_MAIN_REF 가 없어요"
  if [ "$main_tip" != "$target" ] && ! sg merge-base --is-ancestor "$target" "$main_tip" 2>/dev/null; then
    fail "받을 커밋 $(short "$target")이 main($(short "$main_tip"))에 없어요. main에 들어간 커밋만 받아요."
  fi
fi

# ---------- 1. 이 스크립트끼리 겹치지 않게 ----------
if command -v flock >/dev/null 2>&1; then
  exec 9>>"$LOCK_FILE"
  flock -w 300 9 || fail "다른 infra 받기가 5분 넘게 안 끝났어요"
fi

say "== infra 받기 시작 ($PROD_DIR)"
is_dry && say "DRY_RUN=1: 운영 폴더에는 아무것도 쓰지 않아요"

# ---------- 2. 운영 폴더: git 저장소인지, 브랜치, 깨끗한지 ----------
if ! err=$(pg rev-parse --git-dir 2>&1 >/dev/null); then
  printf '%s\n' "$err" | head -5
  fail "운영 폴더를 git으로 못 읽었어요. 'dubious ownership'이면 노트북 cmd에서: wsl -d Ubuntu --exec git config --global --add safe.directory $PROD_DIR"
fi
branch=$(pg symbolic-ref -q --short HEAD 2>/dev/null | tr -d '\r' || true)
[ "$branch" = "$SYNC_BRANCH" ] \
  || fail "운영 폴더가 $SYNC_BRANCH 브랜치가 아니에요(지금: ${branch:-떨어진 HEAD}). 아무것도 하지 않았어요."
dirty=$(pg status --porcelain --untracked-files=no | tr -d '\r')
if [ -n "$dirty" ]; then
  printf '%s\n' "$dirty" | head -20
  fail "운영 폴더에 커밋 안 된 변경이 있어요. 아무것도 하지 않았어요. 노트북에서는 고치지 않아요(개발 PC에서 고쳐 push). 파일이 전부 바뀐 것으로 나오면 줄바꿈·권한 문제예요(SYNC_GIT=git.exe)."
fi
old=$(pg rev-parse --verify -q 'HEAD^{commit}' | tr -d '\r' || true)
[ -n "$old" ] || fail "운영 폴더의 HEAD를 못 읽었어요"
say "지금: $(short "$old")  받을 것: $(short "$target")"

# ---------- 3. 지금 커밋과 받을 커밋의 관계 (받은 저장소 안에서 따진다: 운영 폴더에 아무것도 안 씀) ----------
if [ "$old" = "$target" ]; then
  say "새 커밋 없음(이미 반영됨)"
  write_summary "커밋: \`$(short "$old")\` (변경 없음)$(is_dry && echo ' · DRY_RUN' || true)"
  say "끝 (경고 ${WARNINGS}개)"
  exit 0
fi
sg cat-file -e "$old^{commit}" 2>/dev/null \
  || fail "운영 폴더의 커밋 $(short "$old")이 GitHub 저장소에 없어요(노트북에서 따로 커밋함 → 빨리 감기 불가). 아무것도 하지 않았어요."
if sg merge-base --is-ancestor "$old" "$target" 2>/dev/null; then
  mode=ff
elif sg merge-base --is-ancestor "$target" "$old" 2>/dev/null; then
  if [ "$ALLOW_ROLLBACK" != 1 ]; then
    say "받을 커밋이 지금보다 옛 것 → 아무것도 안 함(노트북이 이미 더 새 커밋). 되돌리려면 rollback_to로."
    write_summary "커밋: \`$(short "$old")\` 그대로(받을 \`$(short "$target")\`은 더 옛 커밋)$(is_dry && echo ' · DRY_RUN' || true)"
    say "끝 (경고 ${WARNINGS}개)"
    exit 0
  fi
  mode=rollback
else
  fail "운영 폴더의 커밋 $(short "$old")과 받을 커밋 $(short "$target")이 갈라져 있어요(빨리 감기 불가). 아무것도 하지 않았어요."
fi
if [ "$mode" = ff ]; then
  say "받을 커밋(빨리 감기):"
  sg log --oneline "$old..$target" | sed 's/^/   /' | head -30
else
  say "되돌릴 커밋(이 커밋들이 빠져요):"
  sg log --oneline "$target..$old" | sed 's/^/   /' | head -30
fi

# ---------- 4. 바뀐 파일 ----------
changed=$(sg diff --name-only "$old" "$target")
n_changed=$(printf '%s\n' "$changed" | grep -c . || true)
say "바뀐 파일 ${n_changed}개"
printf '%s\n' "$changed" | sed 's/^/   /' | head -60
if [ -n "$REINSTALL_PATHS_REGEX" ]; then
  reinstall=$(printf '%s\n' "$changed" | grep -E -- "$REINSTALL_PATHS_REGEX" || true)
fi
monitor_changed=$(printf '%s\n' "$changed" | grep -E '^monitor/' | head -n 1 || true)
live=""
if [ -n "$LIVE_PATHS_REGEX" ]; then
  live=$(printf '%s\n' "$changed" | grep -E -- "$LIVE_PATHS_REGEX" || true)
fi

# ---------- 5. 디스크 여유 (deploy.sh와 같은 형식·같은 방법. 모자라면 아무것도 바꾸지 않는다) ----------
low=""
for spec in $DISK_MIN_FREE_GB; do
  path=${spec%:*}; need=${spec##*:}
  if [ ! -e "$path" ]; then say "디스크 여유: $path 없음(건너뜀)"; continue; fi
  kb=$(timeout 20 df -Pk "$path" 2>/dev/null | awk 'NR==2 { print $4 }' || true)
  case "$kb" in ''|*[!0-9]*) warn "디스크 여유를 못 읽었어요: $path → 이 경로는 확인 없이 진행"; continue ;; esac
  gb=$(awk -v k="$kb" 'BEGIN { printf "%.1f", k / 1048576 }')
  if [ "$kb" -lt $((need * 1048576)) ]; then
    say "디스크 여유: $path ${gb}GB (기준 ${need}GB) ← 모자람"
    low="$low $path(${gb}GB<${need}GB)"
  else
    say "디스크 여유: $path ${gb}GB (기준 ${need}GB)"
  fi
done
[ -z "$low" ] || fail "디스크 여유가 모자라요:$low. 아무것도 바꾸지 않았어요. 노트북에서 공간을 비운 뒤 다시 돌려 주세요."

mode_ko="빨리 감기"; [ "$mode" = rollback ] && mode_ko="되돌리기"

# 다시 돌려야 하는 파일 알림(실행 화면 위쪽에 경고로도 뜬다)
notify_reinstall() {
  [ -n "$reinstall" ] || return 0
  printf '%s\n' "$reinstall" | while IFS= read -r f; do
    printf '::warning::사용자가 노트북에서 다시 돌려야 하는 파일이 바뀜: %s → %s\n' "$f" "$(hint "$f" | tr -d '`')"
  done
}

if is_dry; then
  if [ -n "$live" ]; then
    say "(dry-run) 1분마다 도는 배치 파일이 바뀜 → 실제로는 멈춤 표시${PAUSE_FLAG:+($PAUSE_FLAG)}·한 회차 끝나길 기다린 뒤 받아요:"
    printf '%s\n' "$live" | sed 's/^/   /'
  fi
  if [ "$mode" = ff ]; then say "(dry-run) git fetch <받은 저장소> → git merge --ff-only $(short "$target")"
  else say "(dry-run) git reset --keep $(short "$target")"; fi
  notify_reinstall
  write_summary "DRY_RUN($mode_ko 예정): \`$(short "$old")\` → \`$(short "$target")\` (아무것도 안 바꿈)"
  say "끝 (dry-run, 경고 ${WARNINGS}개)"
  exit 0
fi

# ---------- 6. 도는 중인 배치 파일을 바꾸지 않게 ----------
wait_quiet() {
  [ -n "$QUIET_FILES" ] || return 0
  _end=$(( $(date +%s) + QUIET_WAIT_MAX_SEC ))
  _told=0
  while :; do
    _now=$(date +%s); _stale=""; _seen=0
    for _f in $QUIET_FILES; do
      [ -f "$_f" ] || continue
      _seen=1
      _m=$(stat -c %Y "$_f" 2>/dev/null || echo 0)
      _age=$((_now - _m))
      [ "$_age" -le "$QUIET_FRESH_SEC" ] || _stale="$_stale $(basename "$_f")(${_age}초 전)"
    done
    if [ "$_seen" = 0 ]; then say "감시 스크립트가 쓰는 파일이 하나도 없음 → 기다리지 않고 받아요"; return 0; fi
    if [ -z "$_stale" ]; then
      say "감시 스크립트 한 회차가 방금 끝남 → ${QUIET_SETTLE_SEC}초 뒤 받아요(뒤따르는 host-check가 끝나게)"
      sleep "$QUIET_SETTLE_SEC"
      return 0
    fi
    if [ "$_now" -ge "$_end" ]; then
      warn "감시 스크립트가 ${QUIET_WAIT_MAX_SEC}초 동안 새 회차를 끝내지 않았어요(${_stale# }). 감시 작업이 꺼져 있는 것으로 보고 그대로 받아요."
      return 0
    fi
    if [ "$_told" = 0 ]; then say "감시 스크립트의 이번 회차가 끝나길 기다려요(최대 ${QUIET_WAIT_MAX_SEC}초):${_stale}"; _told=1; fi
    sleep "$QUIET_POLL_SEC"
  done
}
if [ -n "$live" ]; then
  say "1분마다 도는 배치 파일이 바뀜 → 도는 중에 바꾸지 않게 해요:"
  printf '%s\n' "$live" | sed 's/^/   /'
  pause_on
  wait_quiet
fi

# ---------- 7. 받기 ----------
if [ "$mode" = ff ]; then
  src_for_git=$SRC_DIR
  case "$SYNC_GIT" in *.exe) src_for_git=$(wslpath -w "$SRC_DIR") ;; esac
  sg update-ref "$OUT_REF" "$target" || fail "받은 저장소에 임시 이름을 못 만들었어요($OUT_REF)"
  pg fetch -q --no-tags "$src_for_git" "+$OUT_REF:$IN_REF" \
    || fail "받은 저장소에서 가져오지 못했어요(git fetch). 운영 폴더는 그대로예요."
  got=$(pg rev-parse --verify -q "$IN_REF^{commit}" | tr -d '\r' || true)
  [ "$got" = "$target" ] || fail "가져온 커밋($(short "${got:-없음}"))이 받을 커밋($(short "$target"))과 달라요. 운영 폴더는 그대로예요."
  METRICS_CHANGED=1   # 여기부터 운영 폴더를 바꾼다(실패해도 '바꾸다 실패'로 기록)
  pg merge -q --ff-only "$target" \
    || fail "빨리 감기에 실패했어요(위 출력 확인: 커밋 안 된 파일과 겹치면 git이 멈춰요). 운영 폴더는 그대로예요."
  pg update-ref -d "$IN_REF" 2>/dev/null || true
else
  pg cat-file -e "$target^{commit}" 2>/dev/null || fail "운영 폴더에 되돌릴 커밋 $(short "$target")이 없어요"
  METRICS_CHANGED=1
  pg reset -q --keep "$target" || fail "되돌리기에 실패했어요(git reset --keep). 위 출력 확인."
fi
now=$(pg rev-parse HEAD | tr -d '\r')
[ "$now" = "$target" ] || fail "받은 뒤 커밋이 $(short "$now")예요(받을 것 $(short "$target")). 노트북에서 확인해 주세요."
pause_off
pg update-ref "$PREV_REF" "$old" 2>/dev/null || warn "직전 커밋 기록을 못 적었어요($PREV_REF). 되돌릴 때는 커밋 번호 $(short "$old")을 직접 쓰세요."
# GitHub에서 직접 가져온 것이 아니라서 origin/main 표시는 옛 자리에 남는다 → main에 있는 커밋이 확인됐으면 같이 옮긴다
# (노트북에서 git status가 "origin/main보다 앞섬"이라고 나오지 않게. 되돌리기 때는 그대로 둔다)
if [ "$mode" = ff ] && [ -n "$SRC_MAIN_REF" ]; then
  rt="refs/remotes/origin/$SYNC_BRANCH"
  cur=$(pg rev-parse --verify -q "$rt^{commit}" 2>/dev/null | tr -d '\r' || true)
  if [ -n "$cur" ] && [ "$cur" != "$target" ] && pg merge-base --is-ancestor "$cur" "$target" 2>/dev/null; then
    pg update-ref "$rt" "$target" 2>/dev/null || true
  fi
fi
after=$(pg status --porcelain --untracked-files=no | tr -d '\r')
if [ -n "$after" ]; then
  printf '%s\n' "$after" | head -20
  warn "받은 뒤 작업 트리가 바뀐 것으로 보여요(줄바꿈?). .gitattributes, SYNC_GIT을 확인해 주세요."
fi

# ---------- 8. 요약 ----------
echo
say "== 요약"
say "커밋: $(short "$old") → $(short "$target") ($mode_ko), 바뀐 파일 ${n_changed}개"
if [ -n "$reinstall" ]; then
  say "사용자가 노트북에서 다시 돌려야 하는 파일(자동으로 돌리지 않아요):"
  printf '%s\n' "$reinstall" | while IFS= read -r f; do echo "   $f → $(hint "$f" | tr -d '`')"; done
  notify_reinstall
else
  say "다시 돌려야 하는 파일: 없음"
fi
[ -z "$monitor_changed" ] || say "참고: monitor/가 바뀜. OCI 감시 서버에는 자동으로 반영되지 않아요(monitor/SETUP.md)."
say "되돌리기: Actions → Deploy → Run workflow → rollback_to 에 $old"
say "  (노트북에서 급할 때: wsl -d Ubuntu --cd $PROD_DIR --exec git reset --keep $PREV_REF)"
write_summary "커밋: \`$(short "$old")\` → \`$(short "$target")\` ($mode_ko)" "$old"
say "끝 (경고 ${WARNINGS}개)"
