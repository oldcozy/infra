# shellcheck shell=sh
# 배포 결과를 windows_exporter textfile(.prom)로 남기는 도우미. deploy.sh·infra-sync.sh가 `.`으로 읽는다(혼자 돌리지 않음).
# 남긴 파일을 노트북 windows_exporter(9182)가 읽고, OCI Prometheus가 Tailscale로 가져가 그라파나에 보인다.
#
#   DEPLOY_METRICS_DIR   .prom을 쓸 폴더. 기본 /mnt/c/ProgramData/infra-metrics (= Windows C:\ProgramData\infra-metrics,
#                        laptop/config.cmd의 METRICS_DIR). 빈 값이면 기록하지 않음. 폴더는 만들지 않는다
#                        (install-exporter.cmd가 권한과 함께 만든다). 없거나 못 쓰면 경고 한 줄만 찍고 배포 결과는 그대로
#
# 파일: 앱마다 하나 deploy-<앱>.prom (ruda·sseobom·mygpt·infra). 한 파일에는 자기 앱 줄만 있다.
#   왜 앱별 파일인가: windows_exporter 0.32.1 textfile 수집기는 여러 .prom에 **같은 지표 이름**이 있으면 그대로 모아 내보내고,
#   **같은 이름 + 같은 라벨 값**(같은 시계열)이 두 파일에 있을 때만 뒤 파일의 그 줄을 버리고 오류를 낸다
#   (internal/collector/textfile/textfile.go Collect, seriesKey). 앱별 파일은 app 라벨이 달라 겹치지 않고,
#   잠금 없이 각 배포가 자기 파일만 바꿔 끼우면 된다(한 파일을 여러 앱이 다시 쓰면 잠금·읽고 고치기가 필요).
#   HELP 줄은 쓰지 않는다: 같은 이름의 HELP가 파일마다 다르면 Prometheus 클라이언트가 그 지표를 버린다
#   (client_golang registry.go "has help ... but should have"). 스크립트를 고쳐 HELP가 바뀌면 다른 앱 파일은 다음 배포까지
#   옛 글자라 어긋난다 → HELP를 아예 안 쓰면 수집기가 모두 같은 기본 글자를 붙여 늘 맞는다. TYPE·라벨 이름도 바꾸지 않는다.
#
# 지표(app 라벨 = APP_NAME, infra-sync는 infra)
#   infra_deploy_last_timestamp_seconds        마지막 실행이 끝난 시각(유닉스 초). 결과와 상관없이
#   infra_deploy_last_success                  1 = 끝까지 성공(success·skipped), 0 = 실패·취소(failure)
#   infra_deploy_last_changed                  1 = 이번 실행이 서버를 바꾸기 시작함(받기·빌드·연결기 재시작), 0 = 안 바꿈
#                                              (실패인데 0이면 바꾸기 전에 멈춰 서버는 그대로)
#   infra_deploy_last_duration_seconds         마지막 실행에 걸린 초(다른 배포·진행 중 작업을 기다린 시간 포함)
#   infra_deploy_last_success_timestamp_seconds 마지막으로 result=success(실제로 바꾸고 성공)였던 시각. 아직 없으면 줄 없음
#   infra_deploy_info{commit}                  1. commit = 실행이 끝났을 때 운영 폴더 HEAD 앞 7자리(커밋 번호만)
#   infra_deploy_total{result}                 누적 횟수(counter). result = success | skipped | failure
#     success: 바꾼 것이 있고 끝까지 성공 / skipped: 바꿀 것이 없어(새 커밋도 못 끝낸 일도 없음) 확인만 하고 성공 / failure: 실패·취소
#     상태는 따로 두지 않고 직전 deploy-<앱>.prom의 값을 읽어 1 더한다(파일이 없어지면 0부터 = counter 재시작, increase()가 처리)
#   DRY_RUN=1이면 아무것도 쓰지 않는다(시험·미리 보기가 그라파나에 배포로 보이지 않게).
#   설정 오류로 시작도 못 한 실행(exit 2)은 기록하지 않는다(GitHub Actions 실패 메일로 본다).
#
# 쓰는 법: metrics_begin <앱>  → (바꾸기 시작할 때 METRICS_CHANGED=1) → 끝(trap)에서 metrics_finish <종료코드> <커밋>
# 비밀값·.env 내용은 넣지 않는다(넣는 것은 앱 이름·커밋 번호·숫자뿐).

DEPLOY_METRICS_DIR=${DEPLOY_METRICS_DIR-/mnt/c/ProgramData/infra-metrics}
METRICS_APP=""
METRICS_START=""
METRICS_CHANGED=0

metrics_begin() {
  # 라벨 값: 소문자·숫자·_·-만(그 밖은 _)
  METRICS_APP=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_-' '_')
  METRICS_START=$(date +%s)
}

# 직전 파일의 숫자 하나: _metrics_old <파일> <지표 줄 앞부분(라벨 닫는 } 까지)>
_metrics_old() {
  [ -f "$1" ] || return 0
  awk -v p="$2" 'index($0, p " ") == 1 { v = substr($0, length(p) + 2); if (v ~ /^[0-9]+$/) { print v; exit } }' "$1" 2>/dev/null || true
}

# metrics_finish <종료코드> [커밋]. 기록 실패는 경고만(배포 결과를 바꾸지 않는다)
metrics_finish() {
  [ -n "$METRICS_APP" ] || return 0
  if [ "${DRY_RUN:-0}" = 1 ]; then say "(dry-run) 배포 기록(그라파나)은 쓰지 않아요"; return 0; fi
  [ -n "$DEPLOY_METRICS_DIR" ] || return 0
  _md=$DEPLOY_METRICS_DIR
  if [ ! -d "$_md" ] || [ ! -w "$_md" ]; then
    warn "배포 기록 폴더가 없거나 못 써요($_md) → 그라파나 배포 기록 건너뜀(배포 결과와는 상관없음)"
    return 0
  fi
  _ma=$METRICS_APP
  _mf="$_md/deploy-$_ma.prom"
  _mt="$_md/deploy-$_ma.prom.tmp"   # *.prom만 읽으므로 .tmp는 수집기가 무시한다
  _now=$(date +%s)
  _dur=$((_now - ${METRICS_START:-$_now}))
  [ "$_dur" -ge 0 ] || _dur=0
  if [ "$1" != 0 ]; then _res=failure; _ok=0
  elif [ "$METRICS_CHANGED" = 1 ]; then _res=success; _ok=1
  else _res=skipped; _ok=1; fi
  _commit=$(printf '%s' "${2:-}" | tr -dc '0-9a-f' | cut -c1-7)
  _l="app=\"$_ma\""
  _last_ok=$(_metrics_old "$_mf" "infra_deploy_last_success_timestamp_seconds{$_l}")
  [ "$_res" = success ] && _last_ok=$_now
  _ns=$(_metrics_old "$_mf" "infra_deploy_total{$_l,result=\"success\"}"); _ns=${_ns:-0}
  _nk=$(_metrics_old "$_mf" "infra_deploy_total{$_l,result=\"skipped\"}"); _nk=${_nk:-0}
  _nf=$(_metrics_old "$_mf" "infra_deploy_total{$_l,result=\"failure\"}"); _nf=${_nf:-0}
  case "$_res" in success) _ns=$((_ns + 1)) ;; skipped) _nk=$((_nk + 1)) ;; failure) _nf=$((_nf + 1)) ;; esac
  # UTF-8(내용은 ASCII뿐)·BOM 없음·LF. 다 쓴 뒤 mv로 바꿔 끼운다(수집기가 반쯤 쓴 파일을 읽지 않게)
  if ! {
    echo "# TYPE infra_deploy_last_timestamp_seconds gauge"
    echo "infra_deploy_last_timestamp_seconds{$_l} $_now"
    echo "# TYPE infra_deploy_last_success gauge"
    echo "infra_deploy_last_success{$_l} $_ok"
    echo "# TYPE infra_deploy_last_changed gauge"
    echo "infra_deploy_last_changed{$_l} $METRICS_CHANGED"
    echo "# TYPE infra_deploy_last_duration_seconds gauge"
    echo "infra_deploy_last_duration_seconds{$_l} $_dur"
    if [ -n "$_last_ok" ]; then
      echo "# TYPE infra_deploy_last_success_timestamp_seconds gauge"
      echo "infra_deploy_last_success_timestamp_seconds{$_l} $_last_ok"
    fi
    if [ -n "$_commit" ]; then
      echo "# TYPE infra_deploy_info gauge"
      echo "infra_deploy_info{$_l,commit=\"$_commit\"} 1"
    fi
    echo "# TYPE infra_deploy_total counter"
    echo "infra_deploy_total{$_l,result=\"success\"} $_ns"
    echo "infra_deploy_total{$_l,result=\"skipped\"} $_nk"
    echo "infra_deploy_total{$_l,result=\"failure\"} $_nf"
  } > "$_mt" 2>/dev/null; then
    rm -f "$_mt" 2>/dev/null || true
    warn "배포 기록을 못 썼어요($_mt) → 그라파나 배포 기록 건너뜀(배포 결과와는 상관없음)"
    return 0
  fi
  # 수집기가 그 순간 파일을 열고 있으면 Windows에서 바꿔 끼우기가 실패할 수 있다 → 몇 번 다시
  for _ in 1 2 3; do
    if mv -f "$_mt" "$_mf" 2>/dev/null; then
      say "배포 기록(그라파나): $_mf ($_res, ${_dur}초${_commit:+, $_commit})"
      return 0
    fi
    sleep 1
  done
  rm -f "$_mt" 2>/dev/null || true
  warn "배포 기록을 바꿔 끼우지 못했어요($_mf) → 이번 기록 건너뜀(배포 결과와는 상관없음)"
  return 0
}
