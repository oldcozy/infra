#!/bin/sh
# WSL 안쪽 숫자를 textfile 지표(wsl.prom)로 쓴다. WSL systemd 타이머(install.sh)가 1분마다 부른다.
# watchdog과 일부러 따로 돈다(WSL이 굳거나 docker가 안 답해도 watchdog 본래 일에 영향이 없게).
#   1) /proc/meminfo: WSL 메모리 전체·남은 것(MemAvailable)·스왑 사용
#   2) docker stats --no-stream: 컨테이너별 메모리 사용량·한도(앱 라벨: 운영 폴더 이름으로 가림)
#   3) WSL DNS: github.com 이름 찾기 성공(0/1)과 걸린 시간(짧은 시간 제한)
# 12-10 장애(WSL DNS 실패 + Windows 남은 메모리 0.44GB)를 바로 가리려고 만들었다.
# 쓸 때는 임시 파일 → mv. 같은 지표 이름은 이 파일 하나에서만 낸다(다른 .prom과 겹치지 않음, HELP 줄도 한 번).
# 어느 한 가지가 실패해도 나머지는 쓴다. 실패한 것은 그 지표만 빠진다. 끝 코드는 항상 0.
set -u

OUT_DIR=${METRICS_DIR:-/mnt/c/ProgramData/infra-metrics}
MEMINFO=${MEMINFO_FILE:-/proc/meminfo}
DNS_HOST=${WSL_DNS_HOST:-github.com}
DNS_TIMEOUT=${WSL_DNS_TIMEOUT:-3}
DOCKER_TIMEOUT=${WSL_DOCKER_TIMEOUT:-20}
# 앱 = 컨테이너의 compose 운영 폴더(label com.docker.compose.project.working_dir)의 끝 이름. config.cmd의 *_DIR과 같게
RUDA_DIR=${RUDA_DIR:-/mnt/d/prod/ruda}
SSEOBOM_DIR=${SSEOBOM_DIR:-/mnt/d/prod/app}
MYGPT_DIR=${MYGPT_DIR:-/mnt/d/prod/my-gpt}

[ -d "$OUT_DIR" ] || exit 0

tmp="$OUT_DIR/wsl.prom.tmp"
body=$(mktemp "${TMPDIR:-/tmp}/wslm.XXXXXX") || exit 0
trap 'rm -f "$body" "$tmp"' EXIT

now=$(date +%s)
printf '# HELP laptop_wsl_metrics_timestamp_seconds When wsl-metrics.sh last wrote this file (unix seconds). Old = the WSL side stopped reporting.\n# TYPE laptop_wsl_metrics_timestamp_seconds gauge\nlaptop_wsl_metrics_timestamp_seconds %s\n' "$now" >> "$body"

# ---- 1) WSL 메모리 ----
if [ -r "$MEMINFO" ]; then
  awk '
    $1 == "MemTotal:" { t = $2 * 1024 }
    $1 == "MemAvailable:" { a = $2 * 1024; has_a = 1 }
    $1 == "SwapTotal:" { st = $2 * 1024 }
    $1 == "SwapFree:" { sf = $2 * 1024; has_s = 1 }
    END {
      if (t > 0) {
        print "# HELP laptop_wsl_mem_total_bytes MemTotal of the WSL VM (/proc/meminfo)."
        print "# TYPE laptop_wsl_mem_total_bytes gauge"
        printf "laptop_wsl_mem_total_bytes %.0f\n", t
      }
      if (has_a) {
        print "# HELP laptop_wsl_mem_available_bytes MemAvailable of the WSL VM (/proc/meminfo)."
        print "# TYPE laptop_wsl_mem_available_bytes gauge"
        printf "laptop_wsl_mem_available_bytes %.0f\n", a
      }
      if (has_s) {
        print "# HELP laptop_wsl_swap_used_bytes Swap in use inside WSL (SwapTotal - SwapFree)."
        print "# TYPE laptop_wsl_swap_used_bytes gauge"
        printf "laptop_wsl_swap_used_bytes %.0f\n", st - sf
      }
    }' "$MEMINFO" >> "$body" 2>/dev/null || true
fi

# ---- 3) WSL DNS ----
t0=$(date +%s%N 2>/dev/null || echo 0)
dns_ok=0
if timeout "$DNS_TIMEOUT" getent hosts "$DNS_HOST" >/dev/null 2>&1; then dns_ok=1; fi
t1=$(date +%s%N 2>/dev/null || echo 0)
dns_sec=$(awk -v a="$t0" -v b="$t1" 'BEGIN { d = (b - a) / 1e9; if (d < 0) d = 0; printf "%.3f", d }')
printf '# HELP laptop_wsl_dns_ok 1 if WSL could resolve the test name within the time limit, 0 if not.\n# TYPE laptop_wsl_dns_ok gauge\nlaptop_wsl_dns_ok{host="%s"} %s\n' "$DNS_HOST" "$dns_ok" >> "$body"
printf '# HELP laptop_wsl_dns_duration_seconds How long the WSL name lookup took (time limit when it failed).\n# TYPE laptop_wsl_dns_duration_seconds gauge\nlaptop_wsl_dns_duration_seconds{host="%s"} %s\n' "$DNS_HOST" "$dns_sec" >> "$body"

# ---- 2) 컨테이너별 메모리 ----
# docker가 안 답하면 이 부분만 빠진다. stats는 "123.4MiB / 3GiB" 같은 사람용 글자라 바이트로 바꾼다.
if command -v docker >/dev/null 2>&1; then
  stats=$(timeout "$DOCKER_TIMEOUT" docker stats --no-stream --format '{{.ID}}|{{.Name}}|{{.MemUsage}}' 2>/dev/null) || stats=
  dirs=$(timeout "$DOCKER_TIMEOUT" docker ps --format '{{.ID}}|{{.Label "com.docker.compose.project.working_dir"}}' 2>/dev/null) || dirs=
  if [ -n "$stats" ]; then
    {
      printf '%s\n' "$dirs" | sed 's/^/D|/'
      printf '%s\n' "$stats" | sed 's/^/S|/'
    } | awk -F'|' -v ruda="$RUDA_DIR" -v sseobom="$SSEOBOM_DIR" -v mygpt="$MYGPT_DIR" '
      function bytes(s,   n, u) {
        gsub(/ /, "", s)
        n = s + 0
        u = s; sub(/^[0-9.eE+-]+/, "", u)
        if (u == "B") return n
        if (u == "KiB") return n * 1024
        if (u == "MiB") return n * 1048576
        if (u == "GiB") return n * 1073741824
        if (u == "TiB") return n * 1099511627776
        if (u == "kB" || u == "KB") return n * 1000
        if (u == "MB") return n * 1000000
        if (u == "GB") return n * 1000000000
        if (u == "TB") return n * 1000000000000
        return -1
      }
      function base(p,   a, k) { k = split(p, a, "/"); return a[k] }
      BEGIN {
        app[base(ruda)] = "ruda"; app[base(sseobom)] = "sseobom"; app[base(mygpt)] = "mygpt"
      }
      $1 == "D" { wd[$2] = $3 }
      $1 == "S" {
        split($4, mu, " / ")
        used = bytes(mu[1]); lim = bytes(mu[2])
        if (used < 0) next
        id = $2; name = $3
        a = (wd[id] != "" && (base(wd[id]) in app)) ? app[base(wd[id])] : "other"
        n++; ids[n] = name; apps[n] = a; us[n] = used; ls[n] = lim
      }
      END {
        if (n == 0) exit
        print "# HELP laptop_container_mem_bytes Memory in use by the container (docker stats --no-stream). app = ruda / sseobom / mygpt / other."
        print "# TYPE laptop_container_mem_bytes gauge"
        for (i = 1; i <= n; i++) printf "laptop_container_mem_bytes{app=\"%s\",container=\"%s\"} %.0f\n", apps[i], ids[i], us[i]
        print "# HELP laptop_container_mem_limit_bytes Memory limit of the container (docker stats; the whole WSL memory if no limit is set)."
        print "# TYPE laptop_container_mem_limit_bytes gauge"
        for (i = 1; i <= n; i++) if (ls[i] >= 0) printf "laptop_container_mem_limit_bytes{app=\"%s\",container=\"%s\"} %.0f\n", apps[i], ids[i], ls[i]
      }' >> "$body" 2>/dev/null || true
  fi
fi

cp "$body" "$tmp" 2>/dev/null && mv -f "$tmp" "$OUT_DIR/wsl.prom" 2>/dev/null
exit 0
