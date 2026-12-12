# 감시 (monitor 담당, 2026-12-01)

## 목표
OCI 무료 ARM 서버에서 서버 노트북과 두 앱을 감시하고 그라파나로 본다. 알림은 나중(이번엔 안 만듦).

## 알아 둘 사실
- OCI: 사용자가 가입·서버 생성(Ampere A1, Ubuntu 24.04, 2 OCPU/12GB(무료 한도 전부, 12-02 공식 문서 확인. 자리 없으면 1 OCPU/6GB도 가능), 홈 지역 일본(2026-12-01 가입), Always Free만). 공개 포트는 22만.
- 노트북 Tailscale: `desktop-fmb81i0` 100.118.184.104. OCI 서버도 같은 계정 Tailscale에 넣는다(사용자 로그인).
- 노트북 Windows 방화벽: 켜져 있음(도메인·개인·공용). windows_exporter 포트(9182)는 Tailscale 대역 100.64.0.0/10만 허용하는 규칙으로(관리자 cmd, 사용자가 실행).
- 노트북 PowerShell이 잘 안 켜진다. 노트북 쪽 스크립트는 cmd(+`curl.exe`) 우선. 써봄 watchdog은 PowerShell(`scripts/server/watchdog.ps1`, 작업 스케줄러 "WSL 시작" 5분마다)로 이미 돈다 — 읽기만 해서 참고.
- 2026-12-01 실제 장애: Windows에서 `127.0.0.1:8100`(루다)만 응답 없음, 백엔드 컨테이너 IP로는 응답, `wsl --shutdown` 후 다시 켜서 풀림. 바깥에서는 안 보이고 노트북 안쪽에서만 잴 수 있다.
- 바깥 주소: `https://ruda.oldcozy.com`(Access 앞: 쿠키 없이 `/`는 302, `/manifest.webmanifest`·`/icon-192.png`는 200), `https://sseobom.oldcozy.com`(Access 앞 302).
- 메모리(12-01): 노트북 남은 메모리 3.0~3.3GB.

## 할 일
1. `monitor/docker-compose.yml`(OCI, arm64): Prometheus(보관 30일), Blackbox exporter, Grafana(관리자 비밀번호는 `.env`). 버전 고정, 메모리 한도, `restart: unless-stopped`. Grafana는 Tailscale 주소에만 열거나 `tailscale serve`로(공개 포트 없음).
2. `monitor/prometheus.yml`: 노트북 windows_exporter(100.118.184.104:9182) 가져오기, Blackbox로 바깥 주소 확인(위 기대 상태코드).
3. `laptop/`: windows_exporter 설치(winget 또는 MSI, textfile collector 켜기) 안내, **안쪽 확인**(1분마다 cmd로 `127.0.0.1:8100/api/health`, 써봄은 Tailscale 주소 `100.118.184.104:8000/health` 먼저 + `127.0.0.1:8000/health`(12-02 고침) → textfile `.prom`: up 여부·응답 시간), 작업 스케줄러 등록 명령, 방화벽 규칙 명령.
4. **watchdog 하나로**: 써봄 watchdog 동작(WSL 굳음·8000 health 3분 실패 → `wsl --shutdown` 후 다시 켬, 연결기 꺼짐 → 켬, memory.log)에 루다(8100, "import-auto 연결기")를 더한 설계를 `laptop/watchdog`에 만든다. 진행 중 Aside 작업이 있으면 기다리는 규칙. 옮기는 순서(써봄 쪽 기존 작업 끄기)는 문서로만 — 써봄 저장소는 고치지 않는다.
5. `monitor/grafana/`: 데이터소스·대시보드 프로비저닝(노트북 up, CPU·메모리·디스크, 안쪽 8100/8000, 바깥 주소, watchdog이 WSL을 살린 횟수).
6. `monitor/SETUP.md`: OCI 서버에서 사용자가 붙여 넣을 순서(Docker 설치, Tailscale 설치·로그인, compose 올리기, 확인).

## 진행 (2026-12-01 monitor)
- [x] 1 `monitor/docker-compose.yml` (prometheus v3.16.0, blackbox-exporter v0.29.1, grafana 13.3.2 — 셋 다 arm64 있음 확인, 포트는 127.0.0.1만, 그라파나는 `tailscale serve`)
- [x] 2 `monitor/prometheus.yml`, `monitor/blackbox.yml` (302: ruda·sseobom `/`, 200: ruda manifest·icon)
- [x] 3 `laptop/install-exporter.cmd`(windows_exporter 0.32.1 MSI, SHA256 확인, textfile `C:\ProgramData\infra-metrics`, 방화벽 100.64.0.0/10), `laptop/inside-check.cmd`, `laptop/install-tasks.cmd`, `laptop/README.md`
- [x] 4 `laptop/watchdog/` (watchdog.cmd·wsl-bg.cmd·busy-count.sh·agents-memory.ps1, 규칙·옮기는 순서는 README)
- [x] 5 `monitor/grafana/` 데이터소스·대시보드 "서버 노트북"
- [x] 6 `monitor/SETUP.md`
- [x] 7 `laptop/oci-retry/`(12-02 메인이 만듦): OCI A1 2 OCPU/12GB 자리 잡기 재시도(API 키, WSL systemd 타이머 5분). 가짜 OCI 시험 9개 통과. 12-02 14:22 실제 노트북에 걸림(첫 시도 "자리 없음").
- [x] 노트북 watchdog 실제 설치(2026-12-02, 사용자): 옛 "WSL 시작" 끔, 새 작업 셋 등록, 첫 결과 정상. 수집기(windows_exporter)는 OCI 뒤에.
- [x] 고침(12-02): 써봄을 `127.0.0.1:8000`으로만 보던 것 → Tailscale 주소 먼저 + 127.0.0.1, 하나라도 200이면 정상(`config.cmd`의 `SSEOBOM_HEALTH`·`_HEALTH_ALT`·`_HEALTH_WSL`). Aside가 일하는 동안 루프백이 거부되는 이 노트북에서 멀쩡한 써봄 때문에 `wsl --shutdown`을 할 수 있었다. `inside.prom`에 주소별 `laptop_inside_path_up`·`laptop_inside_path_http_status` 추가(기존 `laptop_inside_up`은 라벨 그대로, 뜻만 "하나라도 200"), 대시보드 "안쪽 살아 있음"에 길별 줄.
- [x] 고침(12-02): `busy-count.sh` 써봄은 `python -m app.ops busy`(backend, 안 되면 worker) 먼저, 숫자 줄이 없으면 SQL. SQL의 `trial_executions`는 `('starting','running')`(옛 `'applying'`은 없는 값). 출력 약속 그대로.
- [x] 고침(12-02): `install-tasks.cmd`·`install-exporter.cmd`가 끝날 때(성공·실패 모두) 코드페이지를 되돌림. 스케줄러가 숨겨 돌리는 `watchdog.cmd`·`inside-check.cmd`는 그대로.
- [x] 위 세 가지 실제 노트북 확인(12-03, 사용자가 `git pull` 뒤. 보강 `c408a10`과 함께 깔림, 써봄 `laptop_inside_up 1`. HANDOFF "watchdog 보강 … 실제 노트북에 적용·확인").
- [x] 보강(12-03, 12-02~03에 겪은 일): 자세한 규칙·기준·근거는 `laptop/watchdog/README.md`.
  - 디스크 남은 공간(C 15GB·D 30GB 아래면 로그 1시간 1번, `host.prom`의 `laptop_disk_*`). `dir`로 재고 안 되면 WSL `df`, 못 재면 "못 잼"이 지표에 남음.
  - WSL이 꺼져 있으면(켜지 않고 묻는 확인 `wsl -l --running -q`) 배포 표시가 있어도 켬. 배포 표시 무시 기준 30분 → 10분.
  - WSL을 못 켜면 되풀이 간격을 늘림(1·2·5·10·30분, 꺼진 WSL에는 `--shutdown` 안 함). 멈춤 표시 파일 `C:\ProgramData\infra-deploy\watchdog.pause`.
  - 연결기 PID 살아 있음(`laptop_agent_pid_alive`), 연결기 python 수(`laptop_agent_processes`, 겹침은 로그만), Aside 프로세스 수(`laptop_aside_processes`). 자동 켜기는 Aside만 넣었고 기본은 끔(`ASIDE_AUTOSTART=0`). 연결기 자동 조치는 규칙 초안만.
  - 첫 실패 로그에 curl 끝 코드·걸린 시간·같은 때 WSL 안 응답(1분짜리 깜빡임 원인 가리기). 기준 3분은 그대로.
  - 고침: 한국어 Windows의 새 콘솔에서 `.cmd`의 한글 주석 조각이 명령으로 읽히던 것(12-03 이전 파일도 같은 증상) → 65001로 바꾼 뒤 자기 자신을 새 cmd로 다시 부름. `wsl.exe`의 음수 끝 코드를 성공으로 보던 것.
  - 시험 도구를 `laptop/watchdog/tests/`에 넣음(`test_watchdog.py` 36개, `busy_count_test.sh` 8개 통과). 대시보드에 "노트북 바탕" 줄.
- [x] 연결 상태 주소(12-03): 루다 `GET http://127.0.0.1:8100/api/agent/status.txt`(import-auto `5b09bfd`)를 `config.cmd` 기본값으로. 숫자 넷·다섯(써봄 제안) 모두 읽고, 999999·-1은 "모름", 붙음 0이 3분 이어지면 로그(배포 중에는 안 셈). 지표 `laptop_agent_connected`·`_last_seen_seconds`·`_busy_jobs`·`_logged_out_services`. 써봄도 넣음(12-03, blog-auto `f6f803c`): `/health/agent.txt`를 Tailscale 주소 먼저·안 되면 127.0.0.1(`SSEOBOM_AGENT_STATUS`·`_ALT`), 첫 줄만 읽음, 200이 아니면 못 물어봄. 시험 38개 통과(이 PC). shellcheck 지적 둘 고침. CI의 Windows 시험 실패는 기록을 못 봐서 짐작되는 곳만 고침(`laptop/watchdog/README.md` "시험").
- [x] My GPT(12-03, 세 번째 앱. 노트북에는 아직 없음): `config.cmd`의 `MYGPT_*`(health `127.0.0.1:8200/health`, 폴더 `/mnt/d/prod/my-gpt`, 서비스 `my-gpt`). 운영 폴더가 없으면 조용히 건너뜀(`laptop_app_installed{app="mygpt"} 0`만). 안 될 때는 그 컨테이너만 다시 띄우고(3분, 그 뒤 30분마다) **WSL 다시 켜기 판단에는 넣지 않음**. `busy-count.sh`는 그대로. 대시보드에 "My GPT 설치됨" 칸(다른 그래프는 `app` 라벨로 저절로 줄이 생김). 시험 46개 통과(이 PC).
- [x] 고침(12-03, 실제 노트북에서 본 일): watchdog의 다시 띄우기가 이미지를 빌드할 수 있었음(My GPT 폴더만 받은 직후 13:12에 실제로 빌드). 이제 `app-up.sh`가 `docker compose up -d --no-build`로만 띄운다(세 앱 모두). 이미지가 없으면 띄우지 않고 로그("이미지 없음 … 배포가 처음 빌드함")·`laptop_watchdog_image_missing 1`, 그 앱 때문에 WSL을 다시 켜지도 않음. My GPT "설치됨"은 폴더 + `.env`(이미지는 다시 띄울 때만 봄). 시험 52개 + `app_up_test.sh` 17개 통과(이 PC).
- [x] `app_up_test.sh`를 CI의 ubuntu 단계에 넣음(12-06 cicd `eaeb57a`).
- [x] My GPT 바깥 주소 `https://mygpt.oldcozy.com/`을 Blackbox outside_302에 넣음(12-08, `0137018`, 바깥 5개 모두 1).
- [ ] My GPT 남은 것: 코덱스 로그인 풀림·한도 소진은 health에 없어 지금은 못 봄(앱이 숫자 줄로 알려 주면 넣음).
- [x] 위 보강 실제 노트북 확인(12-03, 사용자. `wsl_state 1`·`wsl_ok 1`·`paused 0`, 디스크·연결기 PID·Aside 수 지표 들어옴). 실제로 아직 못 본 것: WSL 꺼짐에서 켜기, 켜기 실패 때 간격 늘리기, 디스크 기준 아래 로그(시험으로만).
- [x] 앱 쪽 연결 상태 주소를 `config.cmd`에 채움(12-03, 루다 `RUDA_AGENT_STATUS`·써봄 `SSEOBOM_AGENT_STATUS`, 위 "연결 상태 주소").
- [ ] 아직: 연결기 자동 조치(PID 죽음·안 붙음·겹침 정리)는 며칠 숫자를 본 뒤 사용자 승인으로. Aside 자동 켜기는 숨김 실행에서 창이 보이게 뜨는지 노트북에서 본 뒤 켬.
- [x] 작은 무료 서버(E2.1.Micro, 1GB)에 먼저 올릴 준비(2026-12-08, 사용자 "2번" 결정: ARM 시도는 그대로, PAYG 보류).
  - `monitor/docker-compose.micro.yml`: 덮어쓰기 파일. Prometheus 300MB·보관 15일/4GB·동시 조회 4, Grafana 320MB(GOMEMLIMIT 250MiB, 알림·추가 플러그인 끔, 로그 warn), Blackbox 64MB. 켜기는 `.env`의 `COMPOSE_FILE=docker-compose.yml:docker-compose.micro.yml` 한 줄(`.env.example`에 주석으로). `prometheus.yml`·`blackbox.yml`·대시보드는 ARM과 같은 파일(수집 간격도 그대로: 시계열 수천 개라 간격보다 개수가 메모리를 정함).
  - 이미지 세 개 amd64·arm64 둘 다 있음(12-08 `docker manifest inspect`). `docker compose config`(WSL, compose v5.7.1) 기본·Micro 둘 다 통과, `.env`의 `COMPOSE_FILE`로 두 파일이 읽히는 것도 확인.
  - 서버 만들기: **사용자가 OCI 콘솔에서 직접**(이름 `infra-monitor-micro`, x86 Ubuntu 24.04, 기존 VCN·공용 서브넷, `infra-monitor.pub`, 부트 기본 크기). 이유: 한 번만 하는 일이고 Micro는 A1보다 자리가 잘 나며(어림), 노트북에서 돌고 있는 ARM 타이머 스크립트를 건드리지 않는다. 콘솔에서도 며칠 "Out of capacity"면 `oci-retry`에 Micro 한 번 만들기를 넣는 안을 다시 본다. 이름이 `infra-monitor`면 ARM 타이머가 "이미 있음"으로 멈추니 겹치지 않게(`laptop/oci-retry/README.md`에 적음).
  - `monitor/SETUP.md` "작은 서버(Micro)로 먼저 올리기" M0~M8(만들기·스왑 2GB·Docker·Tailscale `oci-monitor-micro`·회사 PC에서 `scp`로 `monitor` 폴더 복사(서버에 GitHub 토큰 안 둠)·올리기·노트북 연결·메모리 보기), 메모리 어림 표(합계 약 520~790MB, 어림), "ARM으로 옮기기"(데이터는 버리기 권함, 옮기는 명령도 적음, Micro 종료 때 부트 볼륨 영구 삭제).
- [x] Micro 실제로 만들고 올리기(12-08, `161.33.153.205`, Tailscale `oci-monitor-micro`, 그라파나 `monitor.oldcozy.com`, 대상 7개 모두 up. 자세한 것은 HANDOFF). 그라파나는 데이터 소스 플러그인을 꺼야 켜짐(`GF_PLUGINS_DISABLE_PLUGINS`).
- [ ] `monitor/SETUP.md` "Micro 메모리 어림"을 실측으로 바꾸고 한도를 다시 본다. 12-08 실측: grafana 140MB, prometheus 31MB, blackbox 17MB, 서버 available 약 527MB, 스왑 약 250MB.
- [x] 실제 OCI에서 확인(12-08, Micro. 노트북 textfile 지표까지 들어옴).
- [ ] cicd와 약속한 배포 중 표시 파일·busy-count.sh를 실제 배포 중에 확인(`laptop/watchdog/README.md` 끝).
- [x] 안쪽 확인 "연결 즉시 끊김(56)"이면 한 번 더(2026-12-10, HANDOFF 5-2): 12-09 기록에서 세 앱이 같은 분에 함께 0(두 길 모두 curl 56·약 0.002초)이 3~10%. `inside-check.cmd`가 첫 바퀴 뒤 1초 안에 받은 56만 모아 1초 한 번 쉬고 주소마다 한 번만(제한 3초) 다시 부른다. 지표 값은 마지막 시도, 새 지표 `laptop_inside_path_retried`. 최악 소요 약 50초(전과 같음). watchdog은 따로 curl을 불러 영향 없음. 시험 3개 더함(빠른 56 → 다시 불러 200, 계속 56 → 두 번까지만, 느린 56 → 안 부름).
- [ ] 위는 이 PC 시험만(가짜 HTTP 서버가 RST로 끊음). 노트북 반영은 infra main 합치기 → infra-sync로 `D:\prod\infra`(예약 작업이 그 파일을 그대로 부르므로 다시 설치 필요 없음). 며칠 뒤 `laptop_inside_up` 0 비율이 줄었는지, 대시보드에 retried를 넣을지 본다.
- [x] 12-10 장애 뒤 지표 더하기(배정 `infra-20261210-metrics`, 클라우드 작업자. **실제 노트북 확인 안 함**): 12-10 08:08~08:38 장애(Windows 남은 메모리 0.44GB, WSL DNS 실패, 러너·터널 끊김)를 바로 가리려고.
  - WSL 안쪽: 새 `laptop/wsl-metrics/wsl-metrics.sh`가 `wsl.prom`을 씀 — `laptop_wsl_mem_total_bytes`·`_mem_available_bytes`·`_swap_used_bytes`(/proc/meminfo), `laptop_container_mem_bytes`·`_mem_limit_bytes{app,container}`(`docker stats --no-stream`, 앱은 compose 운영 폴더 이름으로 가려 ruda·sseobom·mygpt·other), `laptop_wsl_dns_ok`·`_dns_duration_seconds`(github.com, 3초 제한), `laptop_wsl_metrics_timestamp_seconds`.
  - **새 예약 작업이 아니라 WSL systemd 타이머**(`laptop/wsl-metrics/install.sh`, 1분)로 따로 돈다. 이유: `wsl.exe`·`docker stats`가 굳으면 오래 걸려 watchdog(판단 로직)을 늦출 수 있고, DNS는 WSL 안에서 재야 한다. `oci-retry`와 같은 방식. watchdog 판단 로직(다시 띄우기·WSL 다시 켜기·3분·12분·진행 중 작업)은 안 바꿈. 한 부분이 실패해도 나머지는 쓰고 끝 코드 0.
  - Windows쪽 VmmemWSL(없으면 vmmem) 메모리 `laptop_wsl_vmmem_bytes`는 기존 `watchdog/agents-memory.ps1`(5분, PowerShell, 실패해도 되는 부분)이 `agents.prom`에 더함(못 찾으면 줄 없음).
  - OCI ARM 재시도: `oci_retry.py`가 회차마다 `oci-retry.prom`(`laptop_oci_retry_last_result{result}`·`_last_run_timestamp_seconds`·`_runs_total{result}`)을 임시 파일→rename으로 씀. 쓰기 실패는 삼킴, 로그 동작 그대로.
  - 대시보드 `laptop.json`(uid 그대로, version 4): 새 줄 "WSL 안쪽·컨테이너 메모리·DNS·OCI ARM"(칸 id 40~51, 모두 설명 있음). 기존 "남은 메모리"(id 14)는 0.5GB 미만 빨강·1GB 미만 노랑.
  - 시험: `laptop/wsl-metrics/tests/wsl_metrics_test.sh` 24개(가짜 docker·getent·meminfo), `test_oci_retry.py` 22개(지표 8개 더함), `test_watchdog.py` StaticTest(대시보드 지표 이름·설명·색 기준, 위 sh 시험을 같이 돌림).
  - 노트북 반영(메인·사용자): ① infra main 합치기 → infra-sync로 `D:\prod\infra` 갱신(`agents-memory.ps1`·`oci_retry.py`는 이 걸로 저절로 반영. `oci-retry`는 다음 타이머 회차부터). ② 한 번만: `wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/wsl-metrics/install.sh` → `type C:\ProgramData\infra-metrics\wsl.prom`. ③ `oci-retry` 타이머는 보통 사용자로 도는데 그 사용자가 `/mnt/c/ProgramData/infra-metrics`에 쓸 수 있는지 확인(안 되면 `oci-retry.prom`이 안 생김, `laptop/oci-retry/README.md` "감시 지표"). ④ 감시 서버: 대시보드 `scp -i ~/.ssh/oci-infra.key monitor/grafana/dashboards/laptop.json ubuntu@161.33.153.205:infra/monitor/grafana/dashboards/`(1분 안에 저절로 읽음). Prometheus 설정은 바꿀 것 없음(job laptop이 textfile을 다 가져감).
  - 아직 모름: WSL 메모리 부족이 12-10 장애의 원인인지는 이 지표가 쌓여야 가릴 수 있음(추정일 뿐). `docker stats`의 한도는 한도를 안 건 컨테이너면 WSL 전체 메모리로 나옴.
- [x] 12-12 장애 뒤 watchdog 바깥 연결 감시·자동 회복(배정 `infra-20261212-outbound-heal`, 이슈 #8, 클라우드 작업자. **실제 노트북 확인 안 함**): 12-12 10:44 WSL 바깥 통로(virtioproxy)가 꼬여 cloudflared 502·1033, 러너 4개 오프라인, My GPT Codex가 끊겼는데 Windows 인터넷은 멀쩡했다(HANDOFF 5-9). 규칙은 `laptop/watchdog/README.md` 4-2·4-3번.
  - 바깥 연결: watchdog이 매분 Windows(`curl.exe -4`)와 WSL(`outbound-check.sh`)에서 github·openai·cloudflare에 붙어 봄 → `laptop_outbound_ok{side,target}`. Windows 셋 다 OK·WSL 둘 이상 실패가 5분이면 기존 WSL 다시 켜기 길(멈춤·배포 표시·진행 중 작업 기다림·다시 켠 뒤 5분 쉼 그대로). Windows도 실패면 로그만. 같은 까닭으로 다시 켠 뒤 60→120→240분은 또 안 켬(그 뒤 240분, 바깥 연결 1시간 정상이면 60분으로 되돌림. `OUTBOUND_WSL_HOLD*`, 메인 결정).
  - cloudflared·러너만 꼬임: 새 `heal.sh`(WSL root). cloudflared 연결은 앱 compose를 안 바꾸고 `nsenter -n`으로 컨테이너 안 기본 메트릭(127.0.0.1:20241)의 `cloudflared_tunnel_ha_connections`를 읽고, 못 읽으면 `docker compose logs --since 3m`. 3분 넘게 0이면 그 앱만 `docker compose restart cloudflared`. 러너는 `_diag/Runner_*.log`의 ERR가 5분 넘게 이어지면(작업 중·배포 표시면 건너뜀) 그 서비스만 `systemctl restart`. 둘 다 30분 2번.
  - PR #11 검토 반영: heal.sh 끝 표시(`END`)를 LF 줄에서도 찾음, 다시 켠 횟수를 restart 전에 적음, `HEAL_MAX_SEC` 35초·안쪽 제한 더 짧게, 로그 방식은 edge·터널 연결 오류만 셈, `pgrep` 없음·실패면 러너를 안 건드림(경로 없이 한 번 더 찾음), `outbound-check.sh`가 스스로 못 재면 빈 출력.
  - 시험: `heal_test.sh`(81개, CI ubuntu에 넣음), `test_watchdog.py` `OutboundTest`(Windows, CI windows). 대시보드 새 줄 "바깥 연결·자동 조치"(칸 id 60~67).
  - 노트북 반영 뒤 볼 것: `laptop_cloudflared_connections`가 -1이면 메트릭을 못 읽는 것(nsenter 없음·메트릭 포트 다름) → 로그 방식으로 도는지 확인. 러너 `.service` 파일이 있는지. 러너 재연결 줄(`Runner reconnected` 등)의 실제 글은 노트북 `_diag`로 확인 필요.
- [x] 12-12 알림 메일(배정 `infra-20261212-gmail-alert`, 이슈 #9, 클라우드 작업자. **실제 서버 확인 안 함**): Alertmanager(compose·micro 48m)·`alert-rules.yml` 14개·`alertmanager/` 틀(시작할 때 sed로 `.env` 값 대입, 비밀번호는 컨테이너 /tmp 파일)·`.env.example` 빈 칸·SETUP "알림 메일 켜기". 사용자가 할 일: Gmail 앱 비밀번호 만들기·서버 `.env`에 넣기. 남음: 이슈 #8 지표(`laptop_outbound_ok` 등) 규칙은 주석.

## 끝났다고 볼 증거
- compose·prometheus 설정 문법 확인 결과(가능한 만큼), 대시보드 JSON 유효.
- SETUP.md·laptop 안내에 사용자가 할 일이 순서대로.
- 실제 OCI·노트북 확인은 안 됨을 보고에 적는다.
- 12-10 대시보드: "컨테이너별 메모리"·"한도 대비" 칸을 앱별 합계로 바꾸고, 컨테이너별 두 칸은 맨 아래 접힌 row "컨테이너별 자세히"로 옮김(StaticTest도 접힌 row 안 칸을 봄).
