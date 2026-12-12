#!/bin/sh
# cloudflared·러너만 꼬였을 때 그것만 다시 켠다(WSL, root). watchdog.cmd가 1분마다 부른다.
#   쓰는 법: sh heal.sh <gh> <cf> <배포표시> <cf켜기> <러너켜기> <러너폴더> <러너이름들> <루다폴더> <써봄폴더> <MyGPT폴더>
#     gh        1이면 이번 회차에 WSL→api.github.com이 닿음(아니면 러너를 다시 켜지 않는다: 러너 탓이 아님)
#     cf        1이면 WSL 바깥 연결이 정상(WSL→cloudflare.com이 닿고 못 닿는 곳이 1곳 이하). 아니면 cloudflared를 다시 켜지 않는다
#     배포표시  1이면 Windows에 배포 중 표시 파일이 있음(오래돼 watchdog이 무시한 것이라도) → 다시 켜지 않는다
#     cf켜기·러너켜기  1이면 조건이 맞을 때 다시 켬. 0이면 재기·로그만(config.cmd의 HEAL_CLOUDFLARED·HEAL_RUNNER)
#     러너폴더  러너들이 든 폴더(예: /home/young/actions-runner). "-"면 러너를 안 봄
#     러너이름들 쉼표로(예: infra,ruda,sseobom,mygpt). 폴더가 없는 이름은 건너뛴다
#     앱 폴더  compose 운영 폴더. "-"이거나 폴더가 없으면 그 앱은 건너뛴다(My GPT 설치 전)
#   출력(watchdog.cmd가 읽음): "LOG <말>" 줄은 watchdog.log로, 나머지는 watchdog.prom에 붙는 지표. 끝에 "END" 한 줄
#   (END가 없으면 watchdog은 이번 지표를 버린다: 중간에 끊긴 출력이 .prom 형식을 깨지 않게).
#
# 12-12 10:44 WSL 바깥 통로가 막혔다 풀린 뒤에도 cloudflared(QUIC)와 러너 4개가 스스로 다시 붙지 못해 사람이 다시 켰다(HANDOFF 5-9).
#   cloudflared: 연결이 0인 채 CF_BAD_SEC초(3분) 넘게 이어지면 그 앱만 `docker compose restart cloudflared`
#     연결 수는 먼저 cloudflared 메트릭(cloudflared_tunnel_ha_connections)을 읽는다. 앱 compose를 바꾸지 않으려고
#     컨테이너의 네트워크 안으로 들어가(nsenter -n) 기본 메트릭 주소(127.0.0.1:20241~20245)를 WSL의 curl로 부른다.
#     못 읽으면 `docker compose logs --since 3m cloudflared`에서 마지막 "Registered tunnel connection" 뒤에 edge·터널 연결 오류
#     (CF_EDGE_ERR_RE)가 있는지 본다. 앱 쪽 오류(origin에 못 닿음·요청 실패, CF_ORIGIN_ERR_RE)는 터널 연결과 상관없어 세지 않는다.
#   러너: _diag/Runner_*.log(가장 새 것)에서 ERR 줄이 RN_ERR_GAP초 안 간격으로 이어진 지 RN_BAD_SEC초(5분) 넘고
#     그 뒤로 다시 붙었다는 줄이 없으면 그 러너 서비스만 `systemctl restart`. Runner.Worker(작업 중)가 있으면 건드리지 않는다
#     (pgrep이 없거나 실패해 모를 때도 건드리지 않는다).
#   시간: watchdog이 heal.sh 전체를 HEAL_MAX_SEC초(35초)로 끊는다(한 회차가 1분을 넘지 않게). 안쪽 명령 제한은 그보다 짧고,
#     다시 켠 횟수는 다시 켜기 "전에" 적는다(끊겨도 30분 2번 한도가 지켜지게).
#   둘 다 같은 것을 CF_WINDOW초(30분)에 CF_MAX번(2번)까지만. 다시 켤 때마다 로그 한 줄.
# 이 스크립트는 WSL을 끄지 않는다(wsl --shutdown 판단은 watchdog.cmd 한 곳). 빌드하지 않는다. 컨테이너는 cloudflared만 건드린다.
# 기준 값은 아래 환경변수로 바꿀 수 있다(시험용. 노트북에서는 기본값).
set -u

gh=${1-0}
cf=${2-0}
deploying=${3-0}
cf_on=${4-1}
rn_on=${5-1}
rroot=${6--}
rnames=${7-}
d_ruda=${8--}
d_sseobom=${9--}
d_mygpt=${10--}

STATE=${HEAL_STATE_DIR:-/var/lib/infra-watchdog}
NOW=${HEAL_NOW:-$(date +%s)}
CF_BAD_SEC=${CF_BAD_SEC:-180}
CF_PORTS=${CF_METRICS_PORTS:-20241 20242 20243 20244 20245}
CF_LOG_SINCE=${CF_LOG_SINCE:-3m}
RN_BAD_SEC=${RN_BAD_SEC:-300}
RN_ERR_GAP=${RN_ERR_GAP:-300}
# cloudflared 로그에서 "터널이 Cloudflare에 못 붙음"으로 셀 줄과, 그중에서도 빼는 앱 쪽 오류(origin=앱 컨테이너)
CF_EDGE_ERR_RE=${CF_EDGE_ERR_RE:-Failed to dial to edge|Serve tunnel error|Unable to establish connection|Connection terminated|[Ff]ailed to serve|failed to connect to edge|Retrying connection}
CF_ORIGIN_ERR_RE=${CF_ORIGIN_ERR_RE:-Unable to reach the origin service|Request failed|originService|error proxying request}
# 러너가 다시 붙었다는 줄(이 뒤의 ERR만 센다). 정확한 글은 러너 버전마다 다를 수 있어 몇 가지를 같이 본다
RN_OK_RE=${RN_OK_RE:-Runner reconnected|Listening for Jobs|Running job:}
MAX_TIMES=${HEAL_MAX_TIMES:-2}
WINDOW=${HEAL_WINDOW_SEC:-1800}
# 지난번 부른 뒤 이 초가 넘게 지났으면(멈춤·배포 표시·WSL 다시 켬 동안 안 불림) 이어지던 "안 됨" 시각을 버리고 새로 센다
STALE=${HEAL_STALE_SEC:-150}

mkdir -p "$STATE" 2>/dev/null
case $NOW in ''|*[!0-9]*) NOW=$(date +%s) ;; esac

last=$(cat "$STATE/last_run" 2>/dev/null)
case $last in ''|*[!0-9]*) last=0 ;; esac
if [ $((NOW - last)) -gt "$STALE" ]; then
  rm -f "$STATE"/*.bad_since 2>/dev/null
fi
echo "$NOW" > "$STATE/last_run"

logs=
m_conn=
m_cfok=
m_cftot=
m_rnerr=
m_rnok=
m_rnbusy=
m_rntot=

say() { logs="${logs}LOG $*
"; }

# 파일 하나에 숫자 하나
num() { v=$(cat "$1" 2>/dev/null); case $v in ''|*[!0-9]*) v=0 ;; esac; echo "$v"; }

# 최근 WINDOW초 안에 다시 켠 횟수(오래된 시각은 지운다)
recent() {
  f=$1
  [ -f "$f" ] || { echo 0; return; }
  awk -v now="$NOW" -v w="$WINDOW" '$1 ~ /^[0-9]+$/ && now - $1 < w' "$f" > "$f.tmp" 2>/dev/null
  mv -f "$f.tmp" "$f"
  n=$(grep -c . "$f" 2>/dev/null)
  echo "${n:-0}"
}

# "안 됨"이 처음 보인 시각부터 몇 초 됐나(처음이면 지금을 적고 0)
bad_for() {
  f=$1
  s=$(cat "$f" 2>/dev/null)
  case $s in ''|*[!0-9]*) s=$NOW; echo "$s" > "$f" ;; esac
  echo $((NOW - s))
}

# ---------------- cloudflared ----------------
# 결과: CONN(연결 수, 모르면 -1), METHOD(1 메트릭, 2 로그, 0 못 봄), BAD(1 안 붙음, 0 붙음·조용함, -1 모름)
cf_state() {
  dir=$1
  CONN=-1
  METHOD=0
  BAD=-1
  cid=$(cd "$dir" 2>/dev/null && timeout 6 docker compose ps -q cloudflared 2>/dev/null | head -n 1)
  [ -n "$cid" ] || return 0
  pid=$(timeout 4 docker inspect -f '{{.State.Pid}}' "$cid" 2>/dev/null)
  v=
  case $pid in ''|*[!0-9]*|0) ;; *)
    if command -v nsenter >/dev/null 2>&1; then
      for p in $CF_PORTS; do
        v=$(timeout 3 nsenter -t "$pid" -n curl -s -m 2 "http://127.0.0.1:$p/metrics" 2>/dev/null |
          awk '$1 ~ /^cloudflared_tunnel_ha_connections(\{.*\})?$/ { n += $2; hit = 1 } END { if (hit) printf "%d", n }')
        [ -n "$v" ] && break
      done
    fi
    ;;
  esac
  if [ -n "$v" ]; then
    CONN=$v
    METHOD=1
    if [ "$v" -gt 0 ]; then BAD=0; else BAD=1; fi
    return 0
  fi
  # 메트릭을 못 읽음 → 로그. 마지막 "Registered tunnel connection" 뒤에 edge·터널 연결 오류가 있으면 안 붙음.
  # 앱 쪽 오류(Unable to reach the origin service 등)는 터널은 붙어 있다는 뜻이라 세지 않는다. 로그가 조용하면 붙어 있는 것으로 본다
  out=$(cd "$dir" 2>/dev/null && timeout 6 docker compose logs --no-color --since "$CF_LOG_SINCE" cloudflared 2>/dev/null) || return 0
  METHOD=2
  st=$(printf '%s\n' "$out" | awk -v edge="$CF_EDGE_ERR_RE" -v origin="$CF_ORIGIN_ERR_RE" '
    /Registered tunnel connection/ { s = "ok"; next }
    $0 ~ origin { next }
    $0 ~ edge { s = "bad" }
    END { print s }')
  if [ "$st" = bad ]; then BAD=1; else BAD=0; fi
}

cf_one() {
  app=$1
  dir=$2
  [ "$dir" != "-" ] && [ -d "$dir" ] || return 0
  cf_state "$dir"
  f="$STATE/cf_$app"
  if [ "$BAD" = 1 ] && [ "$cf" = 1 ] && [ "$deploying" != 1 ]; then
    secs=$(bad_for "$f.bad_since")
    if [ "$secs" -ge "$CF_BAD_SEC" ]; then
      how="연결 $CONN개, 메트릭"
      [ "$METHOD" = 2 ] && how="로그에 연결 오류만"
      if [ "$cf_on" != 1 ]; then
        [ -f "$f.held" ] || say "$app cloudflared가 Cloudflare에 $((secs / 60))분 넘게 못 붙음($how) - 자동으로 다시 켜기는 설정으로 꺼 둠(HEAL_CLOUDFLARED). 직접 봐 주세요"
        : > "$f.held"
      elif [ "$(recent "$f.restarts")" -ge "$MAX_TIMES" ]; then
        [ -f "$f.held" ] || say "$app cloudflared가 아직 못 붙음($how) - $((WINDOW / 60))분 안에 이미 ${MAX_TIMES}번 다시 켜서 더 하지 않음. 직접 봐 주세요"
        : > "$f.held"
      else
        # 다시 켜기 "전에" 적는다: watchdog이 heal.sh 전체를 HEAL_MAX_SEC초로 끊으므로, 켜는 중에 끊겨도 30분 2번 한도가 지켜지게
        echo "$NOW" >> "$f.restarts"
        echo $(($(num "$f.total") + 1)) > "$f.total"
        rc=0
        (cd "$dir" && timeout 25 docker compose restart cloudflared >/dev/null 2>&1) || rc=$?
        rm -f "$f.bad_since" "$f.held"
        if [ "$rc" = 0 ]; then
          say "$app cloudflared가 Cloudflare에 $((secs / 60))분 넘게 못 붙음($how, WSL 바깥 연결은 정상) → cloudflared만 다시 켬"
        else
          say "$app cloudflared가 Cloudflare에 $((secs / 60))분 넘게 못 붙음($how) → cloudflared 다시 켜기 실패(코드 $rc)"
        fi
      fi
    fi
  else
    # 붙음·모름이거나, WSL 바깥이 막혀(그건 WSL 규칙 몫) 또는 배포 중이라 세지 않음 → 처음부터 다시 센다
    if [ "$BAD" = 0 ] && [ -f "$f.held" ]; then say "$app cloudflared 다시 붙음"; fi
    [ "$BAD" = 1 ] || rm -f "$f.held"
    rm -f "$f.bad_since"
  fi
  m_conn="${m_conn}laptop_cloudflared_connections{app=\"$app\"} $CONN
"
  m_cfok="${m_cfok}laptop_cloudflared_ok{app=\"$app\"} $(case $BAD in 1) echo 0 ;; 0) echo 1 ;; *) echo -1 ;; esac)
"
  m_cftot="${m_cftot}laptop_watchdog_cloudflared_restarts_total{app=\"$app\"} $(num "$f.total")
"
}

# ---------------- 러너 ----------------
# 가장 새 Runner_*.log에서 ERR가 이어진 초(지금도 이어지는 중일 때만. 아니면 0). 로그가 없으면 -1
rn_err_secs() {
  log=$(ls -t "$1"/_diag/Runner_*.log 2>/dev/null | head -n 1)
  [ -n "$log" ] || { echo -1; return; }
  awk -v now="$NOW" -v gap="$RN_ERR_GAP" -v okre="$RN_OK_RE" '
    function ep(s,  y, m, d) {
      y = substr(s, 1, 4) + 0; m = substr(s, 6, 2) + 0; d = substr(s, 9, 2) + 0
      if (m <= 2) { y--; m += 12 }
      return (365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + d - 719469) * 86400 \
        + substr(s, 12, 2) * 3600 + substr(s, 15, 2) * 60 + substr(s, 18, 2)
    }
    /^\[[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z / {
      t = ep(substr($0, 2, 19))
      if ($0 ~ okre) { start = 0; last = 0; next }
      if ($3 == "ERR") { if (last == 0 || t - last > gap) start = t; last = t }
    }
    END { if (last > 0 && now - last <= gap) print last - start; else print 0 }' "$log" 2>/dev/null || echo -1
}

rn_one() {
  name=$1
  d="$rroot/$name"
  [ -d "$d" ] || return 0
  f="$STATE/rn_$name"
  secs=$(rn_err_secs "$d")
  case $secs in ''|*[!0-9-]*) secs=-1 ;; esac
  # 작업 중인지: 먼저 이 러너 폴더의 Runner.Worker, 없으면 경로 없이 한 번 더(폴더를 링크로 부르는 등 경로가 다를 수 있음).
  # pgrep이 없거나 실패(끝 코드 2 이상)하면 모르는 것 → 작업 중으로 보고 건드리지 않는다
  busy=0
  if ! command -v pgrep >/dev/null 2>&1; then
    busy=1
  else
    pgrep -f "$d/bin/Runner.Worker" >/dev/null 2>&1
    prc=$?
    if [ "$prc" = 1 ]; then
      pgrep -f "Runner.Worker" >/dev/null 2>&1
      prc=$?
    fi
    [ "$prc" = 1 ] || busy=1
  fi
  ok=1
  [ "$secs" -lt 0 ] && ok=-1
  [ "$secs" -ge "$RN_BAD_SEC" ] && ok=0
  if [ "$ok" = 0 ]; then
    svc=$(head -n 1 "$d/.service" 2>/dev/null | tr -d '\r')
    why=
    if [ "$gh" != 1 ]; then why=skip
    elif [ "$busy" = 1 ]; then why="작업을 돌리는 중(Runner.Worker 있음, 또는 pgrep으로 못 봄)이라 건드리지 않음"
    elif [ "$deploying" = 1 ]; then why="배포 중 표시가 있어 건드리지 않음"
    elif [ "$rn_on" != 1 ]; then why="자동으로 다시 켜기는 설정으로 꺼 둠(HEAL_RUNNER). 직접 봐 주세요"
    else
      case $svc in
        actions.runner.*.service) ;;
        *) why="서비스 이름을 모름($d/.service 없음). 직접 봐 주세요" ;;
      esac
    fi
    if [ -z "$why" ] && [ "$(recent "$f.restarts")" -ge "$MAX_TIMES" ]; then
      why="$((WINDOW / 60))분 안에 이미 ${MAX_TIMES}번 다시 켜서 더 하지 않음. 직접 봐 주세요"
    fi
    if [ -z "$why" ]; then
      # 다시 켜기 "전에" 적는다(위 cloudflared와 같은 까닭)
      echo "$NOW" >> "$f.restarts"
      echo $(($(num "$f.total") + 1)) > "$f.total"
      rc=0
      timeout 25 systemctl restart "$svc" >/dev/null 2>&1 || rc=$?
      rm -f "$f.held"
      if [ "$rc" = 0 ]; then
        say "러너 $name이 GitHub에 $((secs / 60))분 넘게 못 붙음(_diag에 ERR만, WSL→GitHub은 정상) → 러너 서비스만 다시 켬($svc)"
      else
        say "러너 $name이 GitHub에 $((secs / 60))분 넘게 못 붙음 → 러너 서비스 다시 켜기 실패($svc, 코드 $rc)"
      fi
    elif [ "$why" != skip ]; then
      [ -f "$f.held" ] || say "러너 $name이 GitHub에 $((secs / 60))분 넘게 못 붙음 - $why"
      : > "$f.held"
    fi
  else
    [ -f "$f.held" ] && [ "$ok" = 1 ] && say "러너 $name 다시 붙음"
    [ "$ok" = 1 ] && rm -f "$f.held"
  fi
  m_rnerr="${m_rnerr}laptop_runner_error_seconds{runner=\"$name\"} $secs
"
  m_rnok="${m_rnok}laptop_runner_ok{runner=\"$name\"} $ok
"
  m_rnbusy="${m_rnbusy}laptop_runner_busy{runner=\"$name\"} $busy
"
  m_rntot="${m_rntot}laptop_watchdog_runner_restarts_total{runner=\"$name\"} $(num "$f.total")
"
}

cf_one ruda "$d_ruda"
cf_one sseobom "$d_sseobom"
cf_one mygpt "$d_mygpt"
if [ "$rroot" != "-" ] && [ -d "$rroot" ]; then
  for n in $(echo "$rnames" | tr ',' ' '); do
    case $n in ''|*/*|.*) continue ;; esac
    rn_one "$n"
  done
fi

# 출력: 로그 줄, 지표(이름마다 한 덩어리), END
printf '%s' "$logs"
block() { # 이름 종류 설명 본문
  [ -n "$4" ] || return 0
  printf '# HELP %s %s\n# TYPE %s %s\n%s' "$1" "$3" "$1" "$2" "$4"
}
block laptop_cloudflared_connections gauge "Tunnel connections of the app cloudflared (cloudflared_tunnel_ha_connections), -1 unknown." "$m_conn"
block laptop_cloudflared_ok gauge "1 cloudflared connected to Cloudflare, 0 not, -1 unknown." "$m_cfok"
block laptop_watchdog_cloudflared_restarts_total counter "Times the watchdog restarted only the app cloudflared." "$m_cftot"
block laptop_runner_error_seconds gauge "Seconds the runner diag log has shown only errors (0 fine, -1 no log)." "$m_rnerr"
block laptop_runner_ok gauge "1 runner talks to GitHub, 0 stuck on errors, -1 unknown." "$m_rnok"
block laptop_runner_busy gauge "1 while a runner job may be running (Runner.Worker seen, or pgrep could not tell)." "$m_rnbusy"
block laptop_watchdog_runner_restarts_total counter "Times the watchdog restarted only one runner service." "$m_rntot"
echo END
exit 0
