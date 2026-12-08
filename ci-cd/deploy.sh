#!/bin/sh
# 서버 노트북 공통 배포 스크립트 (WSL 우분투 sh, GitHub 자체 러너가 실행한다).
# infra 저장소 ci-cd/deploy.sh. 앱마다 다른 것은 환경 변수(또는 설정 파일)로만 받는다.
#
#   sh deploy.sh [설정파일]            설정 파일은 KEY=VALUE 줄(sh로 읽음). 환경 변수가 먼저 있으면 그대로 쓴다.
#   DRY_RUN=1 sh deploy.sh ...         작업 트리·docker·Windows는 바꾸지 않고 무엇을 할지만 찍는다(시험용).
#                                      git fetch(원격 브랜치 정보만 갱신)와 진행 중 작업 세기(읽기)는 한다
#
# 순서: git fetch → 바뀐 파일 목록(마지막으로 성공한 배포 커밋부터) → 디스크 여유 확인 → 진행 중 작업 대기
#       → (받기 전 준비 PRE_CMD) → merge --ff-only → 앱 setup/compose → health 확인(실패면 실패로 끝남)
#       → 연결기 코드가 바뀌었으면 그 연결기만 다시 켜기 → 요약 → 성공 기록
#
# 설정(필수 *)
#   APP_NAME*            표시용 이름 (예: ruda)
#   APP_DIR*             노트북의 운영 저장소 WSL 경로 (예: /mnt/d/prod/ruda)
#   DEPLOY_REF           받을 커밋. 워크플로가 github.sha를 넘긴다(CI가 통과한 그 커밋만). 비면 origin/$DEPLOY_BRANCH
#   DEPLOY_BRANCH        기본 main
#   DEPLOY_GIT           git 명령. 기본 git(WSL). 노트북 저장소가 WSL git에서 전부 바뀐 것처럼 보이면 git.exe
#   DEPLOY_SRC_DIR       (비공개 앱 저장소용) 러너가 actions/checkout으로 받아 둔 앱 저장소 폴더. 있으면 github.com(origin)이
#                        아니라 이 로컬 폴더에서 가져온다 → 노트북 WSL git에 로그인·토큰이 없어도 된다(My GPT).
#                        checkout은 fetch-depth: 0(전체 기록)이어야 한다. 가져온 것은 origin/$DEPLOY_BRANCH 자리에 적는다
#   DEPLOY_SRC_REF       그 폴더에서 가져올 참조. 기본 refs/remotes/origin/$DEPLOY_BRANCH
#   SETUP_CMD*           APP_DIR에서 실행할 빌드·실행 명령 (예: sh scripts/server/setup.sh https://...)
#   SETUP_SKIP_REGEX     바뀐 파일이 전부 이 정규식(grep -E)에 맞으면 SETUP_CMD를 건너뜀. 비면 항상 실행
#   SETUP_PATHS_REGEX    (SETUP_SKIP_REGEX 대신) 바뀐 파일 중 하나라도 이 정규식에 맞을 때만 SETUP_CMD 실행(써봄: 앱 코드만)
#   PRE_CMD              받기 직전에 APP_DIR에서 실행할 명령(예: DB 덤프). 실패하면 아무것도 받지 않고 실패.
#                        DEPLOY_OLD·DEPLOY_NEW(커밋)를 환경 변수로 받는다. 새 커밋이 있을 때만 돈다
#   PRE_PATHS_REGEX      바뀐 파일 중 하나라도 이 정규식에 맞을 때만 PRE_CMD 실행. 비면 새 커밋이 있을 때마다
#   NO_PRE               1이면 PRE_CMD를 건너뜀
#   FORCE                1이면 새 커밋이 없어도(바뀐 파일이 빌드와 무관해도) SETUP_CMD와 연결기 재시작을 함(수동 재배포)
#   FIRST_FULL           1이면 성공 기록(아래 "마지막으로 성공한 배포")이 아직 없을 때 FORCE처럼 한 번 전부 함(써봄).
#                        기본 0: 기록이 없으면 서버 HEAD부터 센다(예전 동작)
#   DISK_MIN_FREE_GB     "경로:GB" 목록(빈칸으로 나눔). 받기·준비·빌드 전에 각 경로의 남은 공간이 이보다 적으면
#                        아무것도 바꾸지 않고 실패. 기본 "/:10 /var/lib/docker:10 /mnt/c:10 /mnt/d:20". 빈 값이면 확인 안 함.
#                        없는 경로는 건너뛴다. 근거(2026-12-02 장애): 써봄 이미지(약 2.5GB)+빌드 캐시(약 4GB)를 새로
#                        만들면 6~7GB가 든다 → Docker 데이터가 있는 곳(/)은 10GB. Windows 드라이브가 0이 되면 WSL이
#                        죽고 다시 켜지지도 않는다 → C는 10GB(WSL 스왑·페이지 파일·임시 파일), WSL 디스크와 운영
#                        폴더·DB 덤프가 있는 D는 20GB
#   BUSY_APP             ruda 또는 sseobom: 진행 중 작업 수를 laptop/watchdog/busy-count.sh로 센다(watchdog과 같은 것)
#   BUSY_COUNT_SH        busy-count.sh 경로. 기본: 이 파일 기준 ../laptop/watchdog/busy-count.sh
#   BUSY_CMD             진행 중 작업 수를 숫자 한 줄로 찍는 명령(APP_DIR에서 실행). 둘 다 비면 기다리지 않음.
#                        BUSY_APP도 있으면 BUSY_CMD를 먼저 쓰고, 숫자를 못 읽을 때만 BUSY_APP(busy-count.sh)으로 한 번 더 센다
#                        (써봄: 앱이 주는 명령 python -m app.ops busy가 먼저, 그 명령이 없는 옛 버전이면 busy-count.sh)
#   WAIT_MAX_MIN         진행 중 작업을 기다릴 최대 분. 기본 70. 넘으면 배포하지 않고 실패
#   WAIT_INTERVAL_SEC    기본 30
#   NO_WAIT              1이면 기다리지 않음
#   HEALTH_URLS*         WSL 안에서 확인할 주소, 빈칸으로 나눔. "주소|글자"면 응답 본문에 그 글자가 있어야 OK
#   WIN_HEALTH_URLS      Windows 쪽(curl.exe)에서 확인할 주소. 연결기는 Windows에서 붙으므로 virtioproxy 꼬임을 잡는다
#   WIN_HEALTH_RESTART   Windows 쪽 확인이 처음 실패하면 다시 켤 compose 서비스 이름(1회). 비면 안 함.
#                        여러 개면 WIN_HEALTH_URLS와 같은 순서(안 할 자리는 -). WSL 안 확인이 실패했으면 다시 켜지 않는다
#   WIN_HEALTH_HOST_ENV  APP_DIR/.env의 이 키(주소 값)의 호스트로도 Windows 쪽 확인을 한다(둘 중 하나만 응답하면 OK).
#                        써봄: TRIAL_AGENT_API_BASE(연결기가 실제로 쓰는 주소). 그 호스트는 로그에 찍지 않는다
#   HEALTH_TIMEOUT_SEC   주소마다 기다릴 최대 초. 기본 90
#   AGENT_PATHS_REGEX    바뀐 파일이 이 정규식에 맞으면 연결기를 다시 켬. 비면 안 함
#   AGENT_TASK           Windows 작업 스케줄러 작업 이름 (예: import-auto 연결기)
#   AGENT_CMDLINE        연결기 python 프로세스 명령줄에 들어 있는 글자(이것만 끔) (예: scripts\agent.py serve).
#                        AGENT_PIDFILE이 없을 때(옛 방법)만 꼭 필요
#   AGENT_PIDFILE        연결기가 시작할 때 자기 PID를 적는 Windows 경로(%변수% 가능). 있으면 PowerShell·wmic 없이
#                        그 PID만 끄고, 새 PID가 적히고 살아 있으면 '다시 켬'. 비거나 파일이 없으면 명령줄로 찾는 옛 방법
#                        (예: %LOCALAPPDATA%\import-auto\agent.pid. 2026-12-02: 노트북에서 PowerShell·wmic이 안 돼 확인 실패)
#   AGENT_RESTART        pid(기본, 루다): PID 파일의 python만 끄고 반복 창이 다시 켜길 기다림. 없으면 작업 켜기
#                        task(써봄): 작업이 실행기(PowerShell)를 계속 붙들고 있는 앱. 작업 끝내기 → 그래도 남은 PID 끄기
#                        → 작업 켜기 → PID 파일에 새 PID가 적히고 살아 있으면 '다시 켬'. AGENT_PIDFILE 필수
#   AGENT_RESPAWN_WAIT_SEC  pid 방식에서 반복 창이 다시 켜길 기다릴 초. 기본 50
#   AGENT_START_WAIT_SEC    작업을 켠 뒤 새 PID를 기다릴 초. 기본 60
#   AGENT_POLL_SEC          새 PID를 보는 간격(초). 기본 5
#   DEPLOY_FLAG          배포 중 표시 파일. 기본 /mnt/c/ProgramData/infra-deploy/deploying (빈 값이면 안 만듦)
#   DEPLOY_FLAG_TOUCH_SEC 표시 파일 시각을 새로 고치는 간격(초). 기본 60
#   DEPLOY_METRICS_DIR   배포 결과를 남길 windows_exporter textfile 폴더. 기본 /mnt/c/ProgramData/infra-metrics.
#                        빈 값이면 안 남김. 파일·지표는 deploy-metrics.sh 머리말(앱마다 deploy-<APP_NAME>.prom)
#
# 배포 기록(그라파나): 설정 확인을 지난 실행은 끝날 때(성공·건너뜀·실패·취소 모두, trap) 결과·걸린 시간·커밋을
#   DEPLOY_METRICS_DIR/deploy-<APP_NAME>.prom에 남긴다. 못 남겨도 경고만 하고 배포 결과는 바꾸지 않는다. DRY_RUN은 안 남김.
#
# 배포 중 표시(watchdog과의 약속, laptop/watchdog/README.md "배포(cicd)와의 약속"):
#   실제로 바꾸기 시작할 때(받기 직전) DEPLOY_FLAG를 만들고(앱 이름·시각·PID), 끝나거나 실패·취소돼도(trap) 지운다.
#   있는 동안 watchdog은 컨테이너·WSL을 다시 띄우지 않고 연결기도 켜지 않는다. watchdog은 30분 넘은 표시를 무시하므로
#   살아 있는 동안 DEPLOY_FLAG_TOUCH_SEC마다 파일 시각을 새로 고친다(배포가 죽으면 30분 뒤 자연히 무시됨).
#   진행 중 작업·다른 앱 배포를 기다리는 동안은 아직 아무것도 안 바꿨으므로 표시하지 않는다.
#
# 마지막으로 성공한 배포(2026-12-02 장애 뒤):
#   배포가 끝까지 성공하면(health OK, 연결기도 OK) 그 커밋을 운영 저장소의 git 참조 refs/infra-deploy/last-ok에 적는다
#   (.git 안이라 작업 트리를 더럽히지 않고 D 드라이브에 남는다). 바뀐 파일은 "서버 HEAD → 새 커밋"이 아니라
#   "그 기록 → 새 커밋"으로 센다. 그래서 받기(merge) 뒤 빌드가 죽었거나 health·연결기가 실패했으면, 다음 실행에서
#   새 커밋이 없어도 그때 못 끝낸 빌드·연결기 재시작을 다시 한다.
#   기록이 없으면 서버 HEAD부터 센다(예전 동작). 첫 기록은 빌드를 실제로 하고 성공한 배포에서만 만든다
#   (빌드 없이 지나간 배포가 '옛 이미지 + 새 코드' 상태를 성공으로 적어 버리지 않게).
#   손으로 보기: git -C <운영 폴더> rev-parse --short refs/infra-deploy/last-ok
#   손으로 지우기(다음 배포를 FIRST_FULL/FORCE로 다시 하게): git -C <운영 폴더> update-ref -d refs/infra-deploy/last-ok
#
# 지킬 것: 비밀값을 찍지 않는다. 작업 트리가 더러우면(커밋 안 된 변경) 아무것도 하지 않고 실패한다.
#          python을 통째로 죽이지 않는다(AGENT_CMDLINE이 들어간 프로세스만). wsl --shutdown은 하지 않는다.

set -eu
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

# ---------- 설정 읽기 ----------
if [ $# -ge 1 ]; then
  [ -f "$1" ] || { echo "설정 파일이 없어요: $1" >&2; exit 2; }
  # 이미 환경 변수로 받은 값은 지키고, 비어 있는 것만 파일에서 채운다
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(printf '%s' "$line" | tr -d '\r')
    case "$line" in ''|'#'*) continue ;; esac
    key=${line%%=*}
    case "$key" in *[!A-Za-z0-9_]*|'') echo "설정 줄을 못 읽어요: $line" >&2; exit 2 ;; esac
    eval "cur=\${$key:-}"
    if [ -z "$cur" ]; then
      val=${line#*=}
      # 앞뒤 따옴표 한 겹 벗기기
      case "$val" in \"*\") val=${val#\"}; val=${val%\"} ;; \'*\') val=${val#\'}; val=${val%\'} ;; esac
      eval "$key=\$val"
    fi
  done < "$1"
fi

APP_NAME=${APP_NAME:-}
APP_DIR=${APP_DIR:-}
DEPLOY_BRANCH=${DEPLOY_BRANCH:-main}
DEPLOY_REF=${DEPLOY_REF:-}
DEPLOY_GIT=${DEPLOY_GIT:-git}
DEPLOY_SRC_DIR=${DEPLOY_SRC_DIR:-}
DEPLOY_SRC_REF=${DEPLOY_SRC_REF:-refs/remotes/origin/$DEPLOY_BRANCH}
SETUP_CMD=${SETUP_CMD:-}
SETUP_SKIP_REGEX=${SETUP_SKIP_REGEX:-}
SETUP_PATHS_REGEX=${SETUP_PATHS_REGEX:-}
PRE_CMD=${PRE_CMD:-}
PRE_PATHS_REGEX=${PRE_PATHS_REGEX:-}
NO_PRE=${NO_PRE:-0}
FORCE=${FORCE:-0}
FIRST_FULL=${FIRST_FULL:-0}
DISK_MIN_FREE_GB=${DISK_MIN_FREE_GB-/:10 /var/lib/docker:10 /mnt/c:10 /mnt/d:20}
OK_REF=refs/infra-deploy/last-ok
BUSY_CMD=${BUSY_CMD:-}
BUSY_APP=${BUSY_APP:-}
BUSY_COUNT_SH=${BUSY_COUNT_SH:-$SCRIPT_DIR/../laptop/watchdog/busy-count.sh}
DEPLOY_FLAG=${DEPLOY_FLAG-/mnt/c/ProgramData/infra-deploy/deploying}
DEPLOY_FLAG_TOUCH_SEC=${DEPLOY_FLAG_TOUCH_SEC:-60}
WAIT_MAX_MIN=${WAIT_MAX_MIN:-70}
WAIT_INTERVAL_SEC=${WAIT_INTERVAL_SEC:-30}
NO_WAIT=${NO_WAIT:-0}
HEALTH_URLS=${HEALTH_URLS:-}
WIN_HEALTH_URLS=${WIN_HEALTH_URLS:-}
WIN_HEALTH_RESTART=${WIN_HEALTH_RESTART:-}
WIN_HEALTH_HOST_ENV=${WIN_HEALTH_HOST_ENV:-}
HEALTH_TIMEOUT_SEC=${HEALTH_TIMEOUT_SEC:-90}
AGENT_PATHS_REGEX=${AGENT_PATHS_REGEX:-}
AGENT_TASK=${AGENT_TASK:-}
AGENT_CMDLINE=${AGENT_CMDLINE:-}
AGENT_PIDFILE=${AGENT_PIDFILE:-}
AGENT_RESTART=${AGENT_RESTART:-pid}
AGENT_RESPAWN_WAIT_SEC=${AGENT_RESPAWN_WAIT_SEC:-50}
AGENT_START_WAIT_SEC=${AGENT_START_WAIT_SEC:-60}
AGENT_POLL_SEC=${AGENT_POLL_SEC:-5}
DRY_RUN=${DRY_RUN:-0}

missing=""
for k in APP_NAME APP_DIR SETUP_CMD HEALTH_URLS; do
  eval "v=\${$k}"
  [ -n "$v" ] || missing="$missing $k"
done
if [ -n "$AGENT_PATHS_REGEX" ]; then
  [ -n "$AGENT_TASK" ] || missing="$missing AGENT_TASK"
  # 명령줄로 찾는 옛 방법은 AGENT_CMDLINE이, 작업 방식(task)은 새 PID를 확인할 AGENT_PIDFILE이 있어야 한다
  [ -n "$AGENT_CMDLINE" ] || [ -n "$AGENT_PIDFILE" ] || missing="$missing AGENT_CMDLINE(또는 AGENT_PIDFILE)"
  [ "$AGENT_RESTART" != task ] || [ -n "$AGENT_PIDFILE" ] || missing="$missing AGENT_PIDFILE(AGENT_RESTART=task)"
fi
[ -z "$missing" ] || { echo "설정이 비었어요:$missing" >&2; exit 2; }
case "$AGENT_RESTART" in pid|task) ;; *) echo "AGENT_RESTART는 pid 또는 task: $AGENT_RESTART" >&2; exit 2 ;; esac
case "$WIN_HEALTH_HOST_ENV" in *[!A-Za-z0-9_]*) echo "WIN_HEALTH_HOST_ENV는 .env 키 이름만: $WIN_HEALTH_HOST_ENV" >&2; exit 2 ;; esac
for spec in $DISK_MIN_FREE_GB; do
  case "$spec" in
    /*:*) case "${spec##*:}" in ''|*[!0-9]*) echo "DISK_MIN_FREE_GB는 '경로:GB(숫자)' 목록: $spec" >&2; exit 2 ;; esac ;;
    *) echo "DISK_MIN_FREE_GB는 '경로:GB(숫자)' 목록: $spec" >&2; exit 2 ;;
  esac
done
[ -d "$APP_DIR" ] || { echo "APP_DIR 폴더가 없어요: $APP_DIR" >&2; exit 2; }
# 진행 중 작업 수: watchdog과 같은 busy-count.sh(출력 "루다 써봄")에서 이 앱 칸만 쓴다
BUSY_FALLBACK=""
if [ -n "$BUSY_APP" ]; then
  [ -f "$BUSY_COUNT_SH" ] || { echo "busy-count.sh가 없어요: $BUSY_COUNT_SH" >&2; exit 2; }
  case "$BUSY_APP" in
    ruda)    busy_app_cmd="sh '$BUSY_COUNT_SH' '$APP_DIR' /nonexistent | cut -d' ' -f1" ;;
    sseobom) busy_app_cmd="sh '$BUSY_COUNT_SH' /nonexistent '$APP_DIR' | cut -d' ' -f2" ;;
    *) echo "BUSY_APP은 ruda 또는 sseobom: $BUSY_APP" >&2; exit 2 ;;
  esac
  if [ -z "$BUSY_CMD" ]; then BUSY_CMD=$busy_app_cmd; else BUSY_FALLBACK=$busy_app_cmd; fi
fi

# ---------- 도우미 ----------
say()  { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
warn() { printf '::warning::%s\n' "$*"; WARNINGS=$((WARNINGS + 1)); }
fail() { printf '::error::%s\n' "$*"; exit 1; }
WARNINGS=0
is_dry() { [ "$DRY_RUN" = 1 ]; }
# 배포 기록(그라파나). 파일이 없으면(옛 사본) 기록만 안 하고 배포는 그대로
METRICS_CHANGED=0
if [ -f "$SCRIPT_DIR/deploy-metrics.sh" ]; then
  # shellcheck source=ci-cd/deploy-metrics.sh
  . "$SCRIPT_DIR/deploy-metrics.sh"
else
  metrics_begin() { :; }; metrics_finish() { :; }
fi
# 실행(드라이런이면 찍기만)
run() { if is_dry; then say "(dry-run) $*"; else "$@"; fi; }
g() { "$DEPLOY_GIT" "$@"; }

# 배포 중 표시: 만들기·새로 고치기·지우기(끝·실패·취소 모두)
FLAG_MADE=0
FLAG_TOUCHER=""
flag_on() {
  [ -n "$DEPLOY_FLAG" ] || return 0
  [ "$FLAG_MADE" = 1 ] && return 0
  if is_dry; then say "(dry-run) 배포 중 표시 만들기: $DEPLOY_FLAG"; return 0; fi
  if mkdir -p "$(dirname "$DEPLOY_FLAG")" 2>/dev/null \
     && printf 'app=%s\nstarted=%s\npid=%s\n' "$APP_NAME" "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$$" > "$DEPLOY_FLAG" 2>/dev/null; then
    FLAG_MADE=1
    say "배포 중 표시 만듦: $DEPLOY_FLAG (이 동안 watchdog은 WSL·컨테이너를 다시 켜지 않음)"
    # 파일 시각 새로 고치기(watchdog은 30분 넘은 표시를 무시). touch -c: 지워졌으면 다시 만들지 않음
    ( while sleep "$DEPLOY_FLAG_TOUCH_SEC"; do
        [ -f "$DEPLOY_FLAG" ] || exit 0
        touch -c "$DEPLOY_FLAG" 2>/dev/null || exit 0
      done ) >/dev/null 2>&1 &
    FLAG_TOUCHER=$!
  else
    warn "배포 중 표시를 못 만들었어요($DEPLOY_FLAG). 배포 중에 watchdog이 WSL을 다시 켤 수 있어요."
  fi
}
flag_off() {
  if [ -n "$FLAG_TOUCHER" ]; then kill "$FLAG_TOUCHER" 2>/dev/null || true; FLAG_TOUCHER=""; fi
  if [ "$FLAG_MADE" = 1 ]; then rm -f "$DEPLOY_FLAG" 2>/dev/null || true; FLAG_MADE=0; fi
}
# 끝날 때 운영 폴더 HEAD(배포 기록용. 못 읽으면 빈 값)
head_for_metrics() { (cd "$APP_DIR" 2>/dev/null && g rev-parse -q --verify HEAD 2>/dev/null) || true; }
on_exit() { rc=$?; flag_off; metrics_finish "$rc" "$(head_for_metrics)" || true; exit "$rc"; }
trap on_exit EXIT
# dash는 신호로 끝날 때 EXIT trap을 안 부른다 → 신호를 exit로 바꿔 on_exit가 돌게(GitHub 취소 = INT/TERM)
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# systemd 서비스로 뜬 러너에는 WSL_INTEROP이 없어 Windows 명령(.exe)이 안 될 수 있다 → 가장 새 소켓을 잡는다
if [ -z "${WSL_INTEROP:-}" ]; then
  # shellcheck disable=SC2012 # 소켓 이름은 숫자_interop 뿐
  sock=$(ls -t /run/WSL/*_interop 2>/dev/null | head -n 1 || true)
  [ -n "$sock" ] && export WSL_INTEROP="$sock"
fi

# 여기부터는 끝날 때(성공·건너뜀·실패·취소) 그라파나용 기록을 남긴다(다른 배포를 기다리다 실패한 것도)
metrics_begin "$APP_NAME"

# 같은 노트북의 두 앱(루다·써봄) 배포가 겹치지 않게(GitHub concurrency는 저장소 안에서만 막는다).
# 빌드 두 개가 동시에 돌면 램 12GB 노트북이 버겁다.
LOCK_FILE=${LOCK_FILE:-/tmp/oldcozy-laptop-deploy.lock}
if command -v flock >/dev/null 2>&1; then
  exec 9>>"$LOCK_FILE"
  if ! flock -n 9; then
    say "다른 앱 배포가 진행 중 → 끝나길 기다려요(최대 120분)"
    flock -w 7200 9 || fail "다른 배포가 120분 넘게 안 끝났어요"
  fi
fi

cd "$APP_DIR"
say "== $APP_NAME 배포 시작 ($APP_DIR)"
is_dry && say "DRY_RUN=1: 받기(merge)·빌드·연결기는 실제로 하지 않아요"

# ---------- 1. 작업 트리 깨끗한지, 받을 커밋 ----------
dirty=$(g status --porcelain --untracked-files=no)
if [ -n "$dirty" ]; then
  printf '%s\n' "$dirty" | head -20
  fail "서버 저장소에 커밋 안 된 변경이 있어요. 서버에서는 고치지 않아요(개발 PC에서 고쳐 push). 위 파일을 확인해 주세요."
fi

# 네트워크가 30초 넘게 멈추면 git이 스스로 그만둔다(말없이 멈춰 있지 않게)
if [ -n "$DEPLOY_SRC_DIR" ]; then
  # 비공개 저장소: 러너가 받아 둔 로컬 폴더에서 가져온다(네트워크·로그인 없음). origin/브랜치 자리에 적어 git status도 맞게 보인다
  [ -d "$DEPLOY_SRC_DIR" ] || fail "러너가 받은 앱 저장소 폴더가 없어요: $DEPLOY_SRC_DIR (deploy.yml의 checkout 단계 확인)"
  g fetch -q "$DEPLOY_SRC_DIR" "+$DEPLOY_SRC_REF:refs/remotes/origin/$DEPLOY_BRANCH" \
    || fail "러너가 받은 폴더에서 가져오지 못했어요($DEPLOY_SRC_DIR 의 $DEPLOY_SRC_REF). checkout이 fetch-depth: 0 인지 확인해 주세요."
  say "가져온 곳: 러너가 받은 폴더(github.com에 직접 가지 않음)"
else
  g -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=30 fetch -q origin "$DEPLOY_BRANCH" \
    || fail "git fetch에 실패했어요(네트워크·저장소 권한 확인)"
fi
old=$(g rev-parse HEAD)
if [ -n "$DEPLOY_REF" ]; then
  new=$(g rev-parse --verify -q "$DEPLOY_REF^{commit}") || fail "받을 커밋을 못 찾았어요: $DEPLOY_REF"
else
  new=$(g rev-parse "origin/$DEPLOY_BRANCH")
fi
say "지금: $(printf %.7s "$old")  받을 것: $(printf %.7s "$new")"

if [ "$old" = "$new" ] || g merge-base --is-ancestor "$new" "$old" 2>/dev/null; then
  same=1
  say "새 커밋 없음(이미 반영됨)"
else
  same=0
  g merge-base --is-ancestor "$old" "$new" 2>/dev/null \
    || fail "서버 저장소가 받을 커밋의 조상이 아니에요(빨리 감기 불가). 서버에서 따로 커밋했는지 확인해 주세요."
  say "받을 커밋:"
  g log --oneline "$old..$new" | sed 's/^/   /' | head -30
fi
# 마지막으로 성공한 배포 커밋(base)부터 센다. target = 이 배포가 끝났을 때의 서버 HEAD
target=$new; [ "$same" = 1 ] && target=$old
have_record=1
base=$(g rev-parse --verify -q "$OK_REF^{commit}" 2>/dev/null || true)
if [ -z "$base" ]; then
  have_record=0; base=$old
  say "마지막 성공 배포 기록 없음 → 지금 서버 커밋부터 세요"
elif [ "$base" = "$target" ] || g merge-base --is-ancestor "$base" "$target" 2>/dev/null; then
  say "마지막 성공 배포: $(printf %.7s "$base")"
else
  warn "마지막 성공 배포 기록($(printf %.7s "$base"))이 받을 커밋의 조상이 아니에요 → 지금 서버 커밋부터 세요"
  base=$old
fi
if [ "$base" = "$target" ]; then pending=0; else pending=1; fi
if [ "$pending" = 1 ] && [ "$same" = 1 ]; then
  say "받기는 됐지만 끝까지 성공하지 못한 배포가 있어요($(printf %.7s "$base") → $(printf %.7s "$target")) → 그때 못 한 것을 다시 해요"
fi
full=0
[ "$FORCE" = 1 ] && full=1
if [ "$FIRST_FULL" = 1 ] && [ "$have_record" = 0 ] && [ "$full" = 0 ]; then
  full=1
  say "성공 기록이 없는 첫 배포(FIRST_FULL) → 바뀐 파일과 상관없이 빌드·연결기 재시작을 해요"
fi
if [ "$pending" = 0 ] && [ "$full" != 1 ]; then
  do_setup=0; do_agent=0
else
  do_setup=1; do_agent=0
fi

# ---------- 2. 바뀐 파일 ----------
changed=""
do_pre=0
if [ "$pending" = 1 ]; then
  changed=$(g diff --name-only "$base" "$target")
  say "바뀐 파일 $(printf '%s\n' "$changed" | grep -c .)개 ($(printf %.7s "$base") → $(printf %.7s "$target"))"
  printf '%s\n' "$changed" | sed 's/^/   /' | head -40
  if [ "$full" = 1 ]; then
    :  # 수동 재배포·첫 배포: 바뀐 파일과 상관없이 빌드
  elif [ -n "$SETUP_PATHS_REGEX" ]; then
    if ! printf '%s\n' "$changed" | grep -Eq -- "$SETUP_PATHS_REGEX"; then
      do_setup=0
      say "앱 코드 변경 없음(SETUP_PATHS_REGEX에 맞는 파일 없음) → 빌드 건너뜀"
    fi
  elif [ -n "$SETUP_SKIP_REGEX" ] && ! printf '%s\n' "$changed" | grep -Ev -- "$SETUP_SKIP_REGEX" | grep -q .; then
    do_setup=0
    say "바뀐 파일이 모두 빌드와 무관(SETUP_SKIP_REGEX) → 빌드 건너뜀"
  fi
  if [ -n "$AGENT_PATHS_REGEX" ] && printf '%s\n' "$changed" | grep -Eq -- "$AGENT_PATHS_REGEX"; then
    do_agent=1
  fi
  if [ -n "$PRE_CMD" ] && [ "$NO_PRE" != 1 ]; then
    if [ -z "$PRE_PATHS_REGEX" ] || printf '%s\n' "$changed" | grep -Eq -- "$PRE_PATHS_REGEX"; then do_pre=1; fi
  fi
fi
[ "$full" = 1 ] && [ -n "$AGENT_PATHS_REGEX" ] && do_agent=1

# ---------- 2-1. 디스크 여유 (받기·준비·빌드 전에. 모자라면 아무것도 바꾸지 않는다) ----------
# 2026-12-02: 빌드 중 C 드라이브가 0바이트가 되어 WSL이 내려가고 다시 켜지지도 않았다(루다·써봄 35분 중단)
check_disk() {
  [ -n "$DISK_MIN_FREE_GB" ] || return 0
  _low=""
  for _spec in $DISK_MIN_FREE_GB; do
    _path=${_spec%:*}; _need=${_spec##*:}
    if [ ! -e "$_path" ]; then say "디스크 여유: $_path 없음(건너뜀)"; continue; fi
    _kb=$(timeout 20 df -Pk "$_path" 2>/dev/null | awk 'NR==2 { print $4 }' || true)
    case "$_kb" in ''|*[!0-9]*) warn "디스크 여유를 못 읽었어요: $_path → 이 경로는 확인 없이 진행"; continue ;; esac
    _gb=$(awk -v k="$_kb" 'BEGIN { printf "%.1f", k / 1048576 }')
    if [ "$_kb" -lt $((_need * 1048576)) ]; then
      say "디스크 여유: $_path ${_gb}GB (기준 ${_need}GB) ← 모자람"
      _low="$_low $_path(${_gb}GB<${_need}GB)"
    else
      say "디스크 여유: $_path ${_gb}GB (기준 ${_need}GB)"
    fi
  done
  [ -z "$_low" ] && return 0
  if [ "$same" = 0 ] || [ "$do_setup" = 1 ] || [ "$do_pre" = 1 ]; then
    fail "디스크 여유가 모자라요:$_low. 아무것도 바꾸지 않았어요(받기·빌드 안 함). 노트북에서 공간을 비운 뒤 다시 돌려 주세요."
  fi
  warn "디스크 여유가 모자라요:$_low (이번에는 받을 것·빌드할 것이 없어 확인만 해요)"
}
check_disk

# ---------- 3. 진행 중 작업 기다리기 (받기 전에: 돌고 있는 코드를 바꾸지 않게) ----------
# count_busy <명령>: 숫자만 든 첫 줄을 찍는다(못 읽으면 빈 값)
count_busy() {
  sh -c "$1" 2>/dev/null | tr -d '\r' | grep -E '^[[:space:]]*[0-9]+[[:space:]]*$' | head -n 1 | tr -d '[:space:]' || true
}
waited_any=0
if [ "$do_setup" = 1 ] || [ "$do_agent" = 1 ] || [ "$do_pre" = 1 ]; then
  if [ -n "$BUSY_CMD" ] && [ "$NO_WAIT" != 1 ]; then
    start=$(date +%s)
    while :; do
      if is_dry; then say "(dry-run) 진행 중 작업 세기: $BUSY_CMD"; fi
      busy=$(count_busy "$BUSY_CMD")
      if [ -z "$busy" ] && [ -n "$BUSY_FALLBACK" ]; then
        say "앱의 진행 중 작업 명령이 숫자를 못 냄 → busy-count.sh로 다시 세요"
        busy=$(count_busy "$BUSY_FALLBACK")
      fi
      if [ -z "$busy" ]; then
        warn "진행 중 작업 수를 못 읽었어요(앱이 꺼져 있으면 돌고 있는 작업도 없음) → 그대로 진행"
        break
      fi
      [ "$busy" -eq 0 ] && { say "진행 중 작업 없음"; break; }
      waited=$(( ($(date +%s) - start) / 60 ))
      [ "$waited" -ge "$WAIT_MAX_MIN" ] && fail "진행 중 작업 ${busy}개가 ${WAIT_MAX_MIN}분 안에 안 끝났어요. 배포하지 않았어요. 나중에 다시 돌리거나 NO_WAIT로."
      say "진행 중 작업 ${busy}개 → 기다려요(${waited}/${WAIT_MAX_MIN}분)"
      waited_any=1
      sleep "$WAIT_INTERVAL_SEC"
    done
  fi
fi
# 기다리는 동안 디스크가 찼을 수 있다 → 바꾸기 직전에 한 번 더
if [ "$waited_any" = 1 ]; then check_disk; fi

# ---------- 4. 받기 (여기부터 실제로 바꾼다 → 배포 중 표시) ----------
if [ "$same" = 0 ] || [ "$do_setup" = 1 ] || [ "$do_agent" = 1 ] || [ -n "$WIN_HEALTH_RESTART" ]; then
  flag_on
fi
# 받기 전 준비(예: DB 변경이 들어올 때 덤프). 실패하면 아무것도 받지 않는다
pre_result="안 함"
if [ "$do_pre" = 1 ]; then
  say "== 받기 전 준비: $PRE_CMD"
  if is_dry; then say "(dry-run) sh -c \"$PRE_CMD\""; pre_result="dry-run"
  else
    DEPLOY_OLD=$old DEPLOY_NEW=$new sh -c "$PRE_CMD" \
      || fail "받기 전 준비 명령이 실패했어요. 아무것도 받지 않았어요(위 출력 확인, 건너뛰려면 NO_PRE)."
    pre_result="함"
  fi
elif [ -n "$PRE_CMD" ] && [ "$NO_PRE" = 1 ] && [ "$pending" = 1 ]; then
  say "받기 전 준비 건너뜀(NO_PRE)"
fi
if [ "$same" = 0 ]; then
  is_dry || METRICS_CHANGED=1
  run g merge -q --ff-only "$new"
  if ! is_dry; then
    after=$(g status --porcelain --untracked-files=no)
    [ -z "$after" ] || { printf '%s\n' "$after" | head -20; warn "받은 뒤 작업 트리가 바뀐 것으로 보여요(줄바꿈?). DEPLOY_GIT, .gitattributes를 확인해 주세요."; }
  fi
fi

# ---------- 5. 빌드·실행 ----------
if [ "$do_setup" = 1 ]; then
  say "== 빌드·실행: $SETUP_CMD"
  if is_dry; then say "(dry-run) sh -c \"$SETUP_CMD\""
  else METRICS_CHANGED=1; sh -c "$SETUP_CMD" || fail "빌드·실행 명령이 실패했어요(위 출력 확인)"; fi
else
  say "빌드·실행 건너뜀"
fi

# ---------- 6. health 확인 ----------
# check_url <curl명령> <주소[,다른주소...]|글자>  → 0이면 OK. 주소가 여럿이면 하나만 응답해도 OK
check_url() {
  _curl=$1; _spec=$2
  _urls=${_spec%%|*}; _want=""
  [ "$_urls" != "$_spec" ] && _want=${_spec#*|}
  _end=$(( $(date +%s) + HEALTH_TIMEOUT_SEC ))
  while :; do
    _n=0
    for _url in $(printf '%s' "$_urls" | tr ',' ' '); do
      _n=$((_n + 1))
      _body=$("$_curl" -s -m 5 -w '\n%{http_code}' "$_url" 2>/dev/null | tr -d '\r' || true)
      _code=$(printf '%s\n' "$_body" | tail -n 1)
      case "$_code" in
        2??|3??)
          if [ -z "$_want" ] || printf '%s' "$_body" | grep -qF -- "$_want"; then
            if [ "$_n" = 1 ]; then echo "$_code"; else echo "$_code, ${_n}번째 주소"; fi
            return 0
          fi ;;
      esac
    done
    [ "$(date +%s)" -ge "$_end" ] && { echo "${_code:-응답없음}"; return 1; }
    sleep 3
  done
}
# nth_word <번호> <낱말...>: 낱말이 하나면 늘 그것, 여럿이면 번호째(없거나 - 이면 빈 값)
nth_word() {
  _i=$1; shift
  if [ $# -eq 1 ]; then _w=$1
  elif [ "$_i" -le $# ]; then eval "_w=\${$_i}"
  else _w=""; fi
  [ "$_w" = "-" ] && _w=""
  printf '%s\n' "$_w"
}

health_bad=""
say "== 확인(WSL 안)"
for spec in $HEALTH_URLS; do
  if is_dry; then say "(dry-run) curl $spec"; continue; fi
  if code=$(check_url curl "$spec"); then say "OK  $spec ($code)"
  else say "실패 $spec ($code)"; health_bad="$health_bad $spec"; fi
done

inside_bad=$health_bad

if [ -n "$WIN_HEALTH_URLS" ]; then
  say "== 확인(Windows 쪽, 연결기가 붙는 길)"
  # 연결기가 실제로 쓰는 주소(.env)가 127.0.0.1이 아니면 그 호스트를 먼저 본다(값은 찍지 않는다)
  win_alt_host=""
  if [ -n "$WIN_HEALTH_HOST_ENV" ] && [ -f .env ]; then
    win_alt_host=$(tr -d '\r' < .env \
      | sed -n "s/^[[:space:]]*${WIN_HEALTH_HOST_ENV}[[:space:]]*=[[:space:]]*[\"']\{0,1\}https\{0,1\}:\/\/\([^\/:\"'[:space:]]*\).*/\1/p" \
      | head -n 1)
    case "$win_alt_host" in ''|127.0.0.1|localhost|*[!A-Za-z0-9.-]*) win_alt_host="" ;; esac
    [ -n "$win_alt_host" ] && say "연결기 주소(.env $WIN_HEALTH_HOST_ENV)를 먼저 보고, 그다음 127.0.0.1"
  fi
  win_i=0
  for spec in $WIN_HEALTH_URLS; do
    win_i=$((win_i + 1))
    if is_dry; then say "(dry-run) curl.exe $spec"; continue; fi
    full=$spec
    if [ -n "$win_alt_host" ]; then
      case "$spec" in *://127.0.0.1[:/]*)
        full="$(printf '%s' "${spec%%|*}" | sed "s#://127\.0\.0\.1#://$win_alt_host#"),$spec" ;;
      esac
    fi
    if code=$(check_url curl.exe "$full"); then say "OK  $spec ($code)"; continue; fi
    # shellcheck disable=SC2086 # 서비스 이름 목록을 낱말로 나눠 넘긴다
    svc=$(nth_word "$win_i" $WIN_HEALTH_RESTART)
    if [ -n "$svc" ] && [ -n "$inside_bad" ]; then
      say "Windows에서 응답 없음($code). WSL 안 확인도 실패라 $svc 를 다시 켜지 않아요(컨테이너 쪽 문제)"
    elif [ -n "$svc" ]; then
      say "Windows에서 응답 없음($code) → $svc 재시작(virtioproxy 포트 다시 잡기)"
      docker compose restart "$svc" >/dev/null 2>&1 || true
      if code=$(check_url curl.exe "$full"); then say "OK  $spec ($code, 재시작 뒤)"; continue; fi
    fi
    say "실패 $spec ($code)"; health_bad="$health_bad win:$spec"
  done
fi

if ! is_dry; then
  docker compose ps --format '   {{.Name}}  {{.Status}}' 2>/dev/null || true
fi

# ---------- 7. 연결기 다시 켜기 ----------
# 연결기 python 중 명령줄에 AGENT_CMDLINE이 든 것만 "PID,명령줄"로 찍는다(다른 앱 연결기는 안 건드림)
list_agent_pids() {
  # PowerShell -EncodedCommand(UTF-16LE base64): Windows 인자 따옴표 문제를 피한다. 노트북 PowerShell이 불안정해 60초 제한
  # shellcheck disable=SC2016 # PowerShell 글자라 sh가 펼치면 안 됨
  _ps='Get-CimInstance Win32_Process | Where-Object { $_.Name -in @("python.exe","pythonw.exe","py.exe") } | ForEach-Object { [string]$_.ProcessId + "," + $_.CommandLine }'
  _enc=$(printf '%s' "$_ps" | iconv -f UTF-8 -t UTF-16LE | base64 -w0)
  _out=""
  if command -v wmic.exe >/dev/null 2>&1; then
    _out=$(timeout 60 wmic.exe process where "name='python.exe' or name='pythonw.exe' or name='py.exe'" get ProcessId,CommandLine /format:csv 2>/dev/null \
      | tr -d '\r\000' | awk -F, 'NF>=3 && $NF ~ /^[0-9]+$/ { line=$0; sub(/^[^,]*,/,"",line); sub(/,[0-9]+$/,"",line); print $NF "," line }' || true)
  fi
  if [ -z "$_out" ]; then
    _out=$(timeout 60 powershell.exe -NoProfile -NonInteractive -EncodedCommand "$_enc" 2>/dev/null | tr -d '\r' || true)
  fi
  printf '%s\n' "$_out" | grep -F -- "$AGENT_CMDLINE" || true
}

# 연결기 PID 파일(AGENT_PIDFILE): /로 시작하면 WSL 경로 그대로(권장, 예: /mnt/c/ProgramData/infra-deploy/ruda-agent.pid).
# 아니면 Windows 경로로 보고 cmd.exe가 %변수%를 펼친다(2026-12-02 노트북 러너에서 %LOCALAPPDATA%가 안 풀렸음)
agent_pidfile_path() {
  [ -n "$AGENT_PIDFILE" ] || return 0
  case "$AGENT_PIDFILE" in /*) printf '%s\n' "$AGENT_PIDFILE"; return 0 ;; esac
  _w=$(cd /mnt/c 2>/dev/null || true; timeout 20 cmd.exe /c "echo $AGENT_PIDFILE" 2>/dev/null | tr -d '\r' | tail -n 1 || true)
  case "$_w" in ''|*%*) return 0 ;; esac
  wslpath -u "$_w" 2>/dev/null || true
}
read_pid() { if [ -n "$1" ] && [ -f "$1" ]; then tr -dc '0-9' < "$1"; fi; }
# 그 PID가 python으로 살아 있는가(tasklist는 PowerShell 없이 된다)
pid_alive() {
  [ -n "$1" ] || return 1
  (cd /mnt/c 2>/dev/null || true; timeout 20 tasklist.exe /FI "PID eq $1" /NH /FO CSV 2>/dev/null) | tr -d '\r' | grep -qi '^"py'
}

# new_pid_seen <초>: PID 파일에 옛 것과 다른 PID가 적히고 그 프로세스가 살아 있을 때까지 기다린다
new_pid_seen() {
  _left=$1
  while [ "$_left" -gt 0 ]; do
    sleep "$AGENT_POLL_SEC"; _left=$((_left - AGENT_POLL_SEC))
    new_pid=$(read_pid "$pidfile")
    if [ -n "$new_pid" ] && [ "$new_pid" != "$old_pid" ] && pid_alive "$new_pid"; then return 0; fi
  done
  return 1
}
kill_pid() { (cd /mnt/c 2>/dev/null || true; taskkill.exe /PID "$1" /F) >/dev/null 2>&1; }

agent_result="안 함"
pidfile=""; old_pid=""; new_pid=""
if [ "$do_agent" = 1 ]; then
  say "== 연결기 다시 켜기: $AGENT_TASK"
  if is_dry; then
    say "(dry-run) schtasks.exe /End /TN \"$AGENT_TASK\""
    [ -n "$AGENT_PIDFILE" ] && say "(dry-run) PID 파일 $AGENT_PIDFILE 의 PID를 tasklist로 확인해 끄고, 새 PID가 적히길 기다림"
    [ -n "$AGENT_CMDLINE" ] && say "(dry-run) taskkill.exe /PID <명령줄에 '$AGENT_CMDLINE'가 든 python> /F"
    say "(dry-run) schtasks.exe /Run /TN \"$AGENT_TASK\""
    agent_result="dry-run"
  else
    METRICS_CHANGED=1
    pidfile=$(agent_pidfile_path)
    old_pid=$(read_pid "$pidfile")
    [ -n "$AGENT_PIDFILE" ] && say "PID 파일: ${pidfile:-경로를 못 풂($AGENT_PIDFILE)}, 지금 PID: ${old_pid:-없음}"
  fi
  if ! is_dry && [ "$AGENT_RESTART" = task ] && [ -z "$pidfile" ]; then
    agent_result="재시작 실패(PID 파일 경로를 못 풂: $AGENT_PIDFILE)"
    say "연결기: $agent_result"
  elif ! is_dry && [ "$AGENT_RESTART" = task ]; then
    # 작업 방식(써봄, 2026-12-02). 작업이 실행기(PowerShell)를 계속 붙들고 있고(상태 '실행 중'), 실행기가 꺼지면
    # Job Object로 묶인 연결기 python도 같이 꺼진다. 그래서 작업 끝내기 → 켜기가 실행기까지 새 코드로 바꾼다.
    # 작업을 끝내도 python이 남았으면(묶기 실패) 줄 잠금 때문에 새 연결기가 못 뜨므로 PID 파일의 그 PID만 끈다.
    # schtasks가 러너에서 안 되더라도 PID를 끄면 살아 있는 실행기가 연결기를 다시 켠다(그때는 경고만).
    agent_result="재시작 실패(새 연결기 PID가 안 보임)"
    if (cd /mnt/c 2>/dev/null || true; schtasks.exe /End /TN "$AGENT_TASK") >/dev/null 2>&1; then say "작업 끝냄(실행기와 묶인 연결기가 같이 꺼짐)"
    else say "작업 끝내기 응답이 없거나 이미 꺼져 있음(계속)"; fi
    if [ -n "$old_pid" ]; then
      for _ in 1 2 3 4 5; do pid_alive "$old_pid" || break; sleep 2; done
      if pid_alive "$old_pid"; then
        if kill_pid "$old_pid"; then say "작업을 끝내도 남아 있던 연결기 프로세스 끔: PID $old_pid"
        else say "PID $old_pid 끄기 실패(이미 꺼졌을 수 있음)"; fi
      fi
    else
      sleep 3
    fi
    run_ok=1
    (cd /mnt/c 2>/dev/null || true; schtasks.exe /Run /TN "$AGENT_TASK") >/dev/null 2>&1 || run_ok=0
    if new_pid_seen "$AGENT_START_WAIT_SEC"; then
      agent_result="다시 켬"; say "새 연결기 PID $new_pid"
      [ "$run_ok" = 1 ] || warn "작업 켜기(schtasks)는 실패했지만 살아 있던 실행기가 연결기를 다시 켰어요. 실행기 파일이 바뀌었다면 옛 실행기로 돌아요(작업 '$AGENT_TASK' 확인)."
    elif [ "$run_ok" = 0 ]; then
      agent_result="작업 실행 실패(작업 이름·사용 안 함 확인: $AGENT_TASK)"
    fi
    say "연결기: $agent_result"
    [ "$agent_result" = "다시 켬" ] || warn "연결기를 다시 켜지 못했어요. 노트북에서 작업 스케줄러 '$AGENT_TASK'를 확인해 주세요(꺼져 있거나 옛 코드로 돌 수 있음)."
  elif ! is_dry && [ -n "$pidfile" ]; then
    # PID 파일 방식(2026-12-02). 루다 작업은 `start`로 cmd 반복 창만 띄우고 끝나서 작업 끄기·켜기가 소용없다
    # (켜기는 반복 창을 하나 더 만든다). 그래서 python만 끄고, 반복이 30초 뒤 다시 켠 새 PID를 확인한다.
    # 반복이 없으면(새 PID가 안 적힘) 그때만 작업을 켠다. 연결기끼리 겹치면 늦게 켠 쪽만 남는다(agent.py 끝 코드 3).
    agent_result="재시작 실패(프로세스가 안 보임)"
    if [ -n "$old_pid" ] && pid_alive "$old_pid"; then
      if kill_pid "$old_pid"; then say "연결기 프로세스 끔: PID $old_pid"
      else say "PID $old_pid 끄기 실패(이미 꺼졌을 수 있음)"; fi
      if new_pid_seen "$AGENT_RESPAWN_WAIT_SEC"; then agent_result="다시 켬"; say "새 연결기 PID $new_pid(반복 창이 다시 켬)"; fi
    fi
    if [ "$agent_result" != "다시 켬" ]; then
      say "반복 창이 없어 작업을 켬: $AGENT_TASK"
      if schtasks.exe /Run /TN "$AGENT_TASK" >/dev/null 2>&1; then
        if new_pid_seen "$AGENT_START_WAIT_SEC"; then agent_result="다시 켬"; say "새 연결기 PID $new_pid"; fi
      else
        agent_result="작업 실행 실패(작업 이름 확인: $AGENT_TASK)"
      fi
    fi
    say "연결기: $agent_result"
    [ "$agent_result" = "다시 켬" ] || warn "연결기를 다시 켜지 못했어요. 노트북에서 작업 스케줄러 '$AGENT_TASK'를 확인해 주세요(옛 코드로 돌 수 있음)."
  elif ! is_dry; then
    # 옛 방법(AGENT_PIDFILE 없음): 반복 cmd(작업)를 먼저 끝내야 python을 끈 뒤 옛 cmd가 30초 뒤 다시 켜지 않는다.
    # schtasks /End는 자식 python은 못 끈다 → 명령줄로 골라 끈다.
    schtasks.exe /End /TN "$AGENT_TASK" >/dev/null 2>&1 || say "작업 끝내기 응답이 없거나 이미 꺼져 있음(계속)"
    pids=$(list_agent_pids | cut -d, -f1)
    for p in $pids; do
      if (cd /mnt/c 2>/dev/null || true; taskkill.exe /PID "$p" /F) >/dev/null 2>&1; then say "연결기 프로세스 끔: PID $p"
      else say "PID $p 끄기 실패(이미 꺼졌을 수 있음)"; fi
    done
    sleep 3
    if schtasks.exe /Run /TN "$AGENT_TASK" >/dev/null 2>&1; then
      agent_result="재시작 실패(프로세스가 안 보임)"
      for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
        sleep 5
        if [ -n "$(list_agent_pids)" ]; then agent_result="다시 켬"; break; fi
      done
    else
      agent_result="작업 실행 실패(작업 이름 확인: $AGENT_TASK)"
    fi
    say "연결기: $agent_result"
    [ "$agent_result" = "다시 켬" ] || warn "연결기를 다시 켜지 못했어요. 노트북에서 작업 스케줄러 '$AGENT_TASK'를 확인해 주세요(옛 코드로 돌 수 있음)."
  fi
fi

# ---------- 8. 요약 ----------
head_now=$(g rev-parse --short HEAD)
echo
say "== 요약 ($APP_NAME)"
say "커밋: $(printf %.7s "$old") → $head_now$([ "$same" = 1 ] && echo ' (변경 없음)')"
[ -n "$PRE_CMD" ] && say "받기 전 준비: $pre_result"
say "빌드·실행: $([ "$do_setup" = 1 ] && echo 함 || echo 건너뜀)"
say "연결기: $agent_result"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### $APP_NAME 배포"
    echo "- 커밋: \`$(printf %.7s "$old")\` → \`$head_now\`"
    [ -n "$PRE_CMD" ] && echo "- 받기 전 준비: $pre_result"
    echo "- 빌드·실행: $([ "$do_setup" = 1 ] && echo 함 || echo 건너뜀)"
    echo "- health: $([ -z "$health_bad" ] && echo OK || echo "실패:$health_bad")"
    echo "- 연결기: $agent_result"
    is_dry && echo "- DRY_RUN"
  } >> "$GITHUB_STEP_SUMMARY"
fi
[ -z "$health_bad" ] || fail "health 확인 실패:$health_bad (docker compose logs 확인). 성공 기록은 그대로라 다음 배포가 빌드부터 다시 해요."
case "$agent_result" in 안\ 함|다시\ 켬|dry-run) ;; *) fail "배포는 됐지만 연결기 재시작 실패: $agent_result (성공 기록은 그대로라 다음 배포가 연결기를 다시 켜요)" ;; esac
# 끝까지 성공 → 이 커밋을 '마지막으로 성공한 배포'로 적는다. 첫 기록은 빌드를 실제로 한 배포에서만(머리말 참고)
if is_dry; then
  if [ "$pending" = 1 ] || [ "$have_record" = 0 ]; then say "(dry-run) 성공 기록은 바꾸지 않아요($OK_REF)"; fi
elif [ "$have_record" = 0 ] && [ "$do_setup" != 1 ]; then
  say "성공 기록은 아직 만들지 않아요(기록이 없고 이번에 빌드를 하지 않음. 빌드까지 성공한 배포에서 만들어요)"
else
  now_head=$(g rev-parse HEAD)
  if [ "$(g rev-parse --verify -q "$OK_REF^{commit}" 2>/dev/null || true)" != "$now_head" ]; then
    if g update-ref "$OK_REF" "$now_head" 2>/dev/null; then say "성공 기록: $(printf %.7s "$now_head") ($OK_REF)"
    else warn "성공 기록을 못 적었어요($OK_REF). 다음 배포가 바뀐 파일을 더 넓게 볼 수 있어요."; fi
  fi
fi
flag_off
say "배포 끝 (경고 ${WARNINGS}개)"
