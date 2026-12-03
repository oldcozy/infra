#!/bin/sh
# 지금 진행 중인 Aside·워커 작업 수를 센다(WSL 안, root로 실행: docker를 써야 해서).
#   사용: sh busy-count.sh <루다 폴더> <써봄 폴더>      예: sh busy-count.sh /mnt/d/prod/ruda /mnt/d/prod/app
#   출력: 한 줄 "루다 써봄"  (못 읽은 쪽은 -1. 컨테이너가 꺼졌거나 표가 바뀌었을 때)
# watchdog이 wsl --shutdown 전에 부른다(진행 중이면 기다림). 배포(ci-cd/deploy.sh)도 같은 것을 쓴다.
# 루다: jobs 표. 써봄: 앱 명령 `python -m app.ops busy`(작업 종류는 써봄이 관리)가 먼저,
#       그 명령이 없는 옛 버전이면 SQL(아래)로 센다. 써봄 표 이름이 바뀌면 SQL을 같이 고친다.
# 어떤 파일도 고치지 않는다(읽기만).

ruda_dir=${1:-/mnt/d/prod/ruda}
sseobom_dir=${2:-/mnt/d/prod/app}

# 표준 입력에서 "숫자만 있는 첫 줄"을 골라 숫자만 낸다(없으면 빈 줄도 안 냄)
first_number() {
    tr -d '\r' | grep -E '^[[:space:]]*[0-9]+[[:space:]]*$' | head -n 1 | tr -d '[:space:]'
}

count_ruda() {
    cd "$ruda_dir" 2>/dev/null || { echo -1; return; }
    # 루다: jobs.status = running (queued → running → done/failed/...). SQLite를 읽기 전용으로 연다
    out=$(timeout 30 docker compose exec -T backend python -c "
import sqlite3
c = sqlite3.connect('file:/app/data/app.db?mode=ro', uri=True)
print(c.execute(\"select count(*) from jobs where status = 'running'\").fetchone()[0])
" 2>/dev/null </dev/null | first_number)
    echo "${out:--1}"
}

count_sseobom() {
    cd "$sseobom_dir" 2>/dev/null || { echo -1; return; }
    # 1) 앱 명령(써봄 deploy.ps1의 Get-BusyJobs와 같음): 첫 줄에 숫자 하나. backend가 꺼져 있으면 worker로
    for svc in backend worker; do
        out=$(timeout 45 docker compose exec -T "$svc" python -m app.ops busy 2>/dev/null </dev/null | first_number)
        if [ -n "$out" ]; then
            echo "$out"
            return
        fi
    done
    # 2) app.ops가 없는 옛 버전(No module named app.ops): SQL로 센다. 워커가 글 쓰는 중인지는 여기서 못 센다
    # $POSTGRES_USER·$POSTGRES_DB는 컨테이너 안에서 풀려야 해서 작은따옴표로 둔다
    # shellcheck disable=SC2016
    out=$(timeout 30 docker compose exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tA' 2>/dev/null <<'SQL' | first_number
select (select count(*) from trial_executions where status in ('starting','running'))
     + (select count(*) from trial_picks where status='running')
     + (select count(*) from trial_checks where status='running')
     + (select count(*) from review_syncs where status='running')
     + (select count(*) from product_reviews where status='posting' and claim_token<>'')
     + (select count(*) from posts where status='generating');
SQL
)
    echo "${out:--1}"
}

echo "$(count_ruda) $(count_sseobom)"
