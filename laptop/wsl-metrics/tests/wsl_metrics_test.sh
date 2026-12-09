#!/bin/sh
# wsl-metrics.sh 시험: 가짜 meminfo·docker·getent로. 쓰는 법: sh laptop/wsl-metrics/tests/wsl_metrics_test.sh
here=$(cd "$(dirname "$0")" && pwd)
script="$here/../wsl-metrics.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pass=0; fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "실패: $1"; }
has() { grep -qF -- "$2" "$1" && ok || bad "$3 (없음: $2)"; }
hasnt() { grep -qF -- "$2" "$1" && bad "$3 (있으면 안 됨: $2)" || ok; }

mkdir -p "$work/bin" "$work/out"
cat > "$work/meminfo" <<'M'
MemTotal:        8000000 kB
MemFree:          100000 kB
MemAvailable:    2000000 kB
SwapTotal:       2097152 kB
SwapFree:        1048576 kB
M
cat > "$work/bin/docker" <<'D'
#!/bin/sh
case "$1" in
  stats) [ -n "${FAKE_DOCKER_FAIL:-}" ] && exit 1
    echo 'aaa111|ruda-backend-1|512MiB / 2GiB'
    echo 'bbb222|app-backend-1|1.5GiB / 3GiB'
    echo 'ccc333|my-gpt-1|100kB / 1GB'
    echo 'ddd444|stray|10MiB / 7.5GiB' ;;
  ps) echo 'aaa111|/mnt/d/prod/ruda'; echo 'bbb222|/mnt/d/prod/app'; echo 'ccc333|/mnt/d/prod/my-gpt'; echo 'ddd444|' ;;
esac
D
cat > "$work/bin/getent" <<'G'
#!/bin/sh
[ -n "${FAKE_DNS_FAIL:-}" ] && exit 2
echo "140.82.112.3 github.com"
G
chmod +x "$work/bin/docker" "$work/bin/getent"
run() { PATH="$work/bin:$PATH" METRICS_DIR="$work/out" MEMINFO_FILE="$work/meminfo" TMPDIR="$work" sh "$script"; echo $?; }
P="$work/out/wsl.prom"

# 1 보통
[ "$(run)" = 0 ] && ok || bad "끝 코드 0"
has "$P" 'laptop_wsl_mem_total_bytes 8192000000' "1 MemTotal"
has "$P" 'laptop_wsl_mem_available_bytes 2048000000' "1 MemAvailable"
has "$P" 'laptop_wsl_swap_used_bytes 1073741824' "1 스왑 사용"
has "$P" 'laptop_wsl_dns_ok{host="github.com"} 1' "1 DNS 성공"
has "$P" 'laptop_wsl_dns_duration_seconds{host="github.com"}' "1 DNS 시간"
has "$P" 'laptop_container_mem_bytes{app="ruda",container="ruda-backend-1"} 536870912' "1 루다 컨테이너"
has "$P" 'laptop_container_mem_limit_bytes{app="ruda",container="ruda-backend-1"} 2147483648' "1 루다 한도"
has "$P" 'laptop_container_mem_bytes{app="sseobom",container="app-backend-1"} 1610612736' "1 써봄(1.5GiB)"
has "$P" 'laptop_container_mem_bytes{app="mygpt",container="my-gpt-1"} 100000' "1 MyGPT(kB)"
has "$P" 'laptop_container_mem_limit_bytes{app="mygpt",container="my-gpt-1"} 1000000000' "1 MyGPT 한도(GB)"
has "$P" 'laptop_container_mem_bytes{app="other",container="stray"}' "1 라벨 없는 컨테이너는 other"
has "$P" 'laptop_wsl_metrics_timestamp_seconds' "1 시각"
[ ! -e "$P.tmp" ] && [ ! -e "$work/out/wsl.prom.tmp" ] && ok || bad "1 임시 파일이 남음"
[ "$(grep -c '^# HELP laptop_container_mem_bytes' "$P")" = 1 ] && ok || bad "1 HELP 한 번만"

# 2 DNS 실패 → 0, 나머지는 그대로
FAKE_DNS_FAIL=1 run >/dev/null
has "$P" 'laptop_wsl_dns_ok{host="github.com"} 0' "2 DNS 실패 0"
has "$P" 'laptop_wsl_mem_available_bytes' "2 메모리는 그대로"

# 3 docker 실패 → 컨테이너 지표만 빠짐, 끝 코드 0
rm -f "$P"
[ "$(FAKE_DOCKER_FAIL=1 run)" = 0 ] && ok || bad "3 끝 코드 0"
hasnt "$P" 'laptop_container_mem_bytes' "3 컨테이너 지표 없음"
has "$P" 'laptop_wsl_mem_total_bytes' "3 메모리는 씀"
has "$P" 'laptop_wsl_dns_ok' "3 DNS는 씀"

# 4 meminfo 없음 → 그 부분만 빠짐
rm -f "$P"
PATH="$work/bin:$PATH" METRICS_DIR="$work/out" MEMINFO_FILE="$work/none" TMPDIR="$work" sh "$script"
hasnt "$P" 'laptop_wsl_mem_total_bytes' "4 meminfo 없으면 메모리 줄 없음"
has "$P" 'laptop_container_mem_bytes' "4 컨테이너는 씀"

# 5 폴더가 없으면 조용히 끝(끝 코드 0, 아무것도 안 만듦)
PATH="$work/bin:$PATH" METRICS_DIR="$work/없음" MEMINFO_FILE="$work/meminfo" TMPDIR="$work" sh "$script"
[ $? -eq 0 ] && [ ! -e "$work/없음" ] && ok || bad "5 폴더 없음"

echo "결과: 통과 $pass, 실패 $fail"
[ "$fail" -eq 0 ]
