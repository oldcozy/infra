# 인계

infra 메인 세션이 여기서 이어 간다. 2026-12-01~02 작업은 루다(import-auto) 메인 세션이 대신 했다(사용자와 그 세션에서 얘기 중이었음).
앞으로 infra 일(배포 스크립트·감시·노트북)은 이 저장소 메인 세션에서 하고, 앱 저장소에 넣을 파일은 각 앱 메인 세션에 전달한다.

## 장애 기록: 2026-12-02 16:11~16:46 루다·써봄 둘 다 내려감 (C 드라이브 가득)
- 경위: 써봄 자동 배포 첫 실행(Deploy #1, 36커밋). 16:08:20 `docker compose up -d --build` 시작 → 16:11쯤 노트북 **C 드라이브 0바이트**(117GB) → WSL이 내려가고 16:21 러너 연결 끊김으로 배포 실패. 루다 주소 530, 써봄 주소 Cloudflare 1033.
- WSL은 `Wsl/Service/CreateInstance/E_FAIL`(오류 코드 6, 단계 2)로 다시 켜지지도 않았다. WSL 디스크(`ext4.vhdx` 31GB)가 C(`C:\Users\young\AppData\Local\wsl\{1e98309b-...}\`)에 있었다.
- 복구(사용자가 노트북에서, infra 메인 안내): `robocopy`로 vhdx를 `D:\wsl-backup\ext4.vhdx`에 복사 → `wsl --manage Ubuntu --move D:\wsl\Ubuntu` → C에 31GB 생김 → 16:44 WSL 켜짐, 컨테이너 저절로 올라옴 → 16:46 루다 바깥 200, 써봄 정상(써봄 메인 확인). 남은 `deploying` 표시 파일은 사용자가 지움. 러너 둘·OCI 타이머 `active` 확인.
- 지금: **WSL 디스크는 D 드라이브**(`D:\wsl\Ubuntu\ext4.vhdx`). 써봄 컨테이너는 옛 이미지(빌드 못 끝냄), 운영 폴더는 새 커밋(`359eef2`)까지 받은 상태. 써봄 연결기는 옛 코드. 써봄 메인은 다시 빌드할 방법이 정해질 때까지 push하지 않기로 함(push하면 또 전체 빌드).
- **그 뒤(같은 날 17:22~17:25) 써봄 다시 배포 성공**: cicd가 배포를 고침(`4944633`: 받기 전 디스크 확인, 한 서비스씩 빌드, 마지막 성공 배포 기록 `refs/infra-deploy/last-ok`, 써봄 틀 `FIRST_FULL`). 써봄 메인이 새 `deploy.yml`을 `[skip ci]`로 올림(`928fe58`) → 메인이 Actions에서 Deploy #2 dry_run(정상: `/` 928.7GB, `/mnt/c` 29.1GB, `/mnt/d` 739.2GB, FIRST_FULL로 전체 빌드 계획) → Deploy #3 실제(2분 36초, 경고 0개): backend → worker → frontend 빌드, WSL 안·Windows 쪽 응답 200, 연결기 "작업 끝냄" → 8초 뒤 "새 연결기 PID 11416"(옛 19644) → "성공 기록: 928fe58". 배포 중 운영은 끊기지 않음(써봄 메인이 로그인된 화면으로 확인, 루다 바깥 200). **이로써 써봄 자동 배포와 `schtasks` 방식 연결기 재시작이 실제 노트북에서 확인됨.** 사용자 승인: 써봄 커밋·push는 "이번 작업만".
- **C 드라이브 정리(12-03 아침, 사용자가 Windows "디스크 정리"로)**: 범인은 `Windows.old`(이전 Windows 설치 22.4GB, 11-24 업그레이드 때 생김)였다. 이전 Windows 설치·업그레이드 로그·임시 파일을 지워 여유 29GB → **47GB**(118GB 중 72GB 사용). 남은 것: 사용자 폴더 20GB(AppData 16GB, Aside 1.3GB), `C:\$GetCurrent` 6.5GB(업데이트 잔여물, 그대로 둠), Windows·프로그램 약 39GB. D는 739GB 여유.
- **밤사이 watchdog 기록(12-02 저녁~12-03 아침)**: (1) 01:20~01:25 루다만 Windows에서 3분 응답 없음 + WSL 안에서는 응답 → "중계 꼬임"으로 `wsl --shutdown` 뒤 다시 켬, 2분 뒤 둘 다 회복. **watchdog의 첫 실제 자동 복구**. 그 뒤 두 연결기는 스스로 다시 붙음(사용자가 화면으로 확인). (2) "응답 없음 → 1분 만에 돌아옴"이 밤새 서른 번쯤(루다·써봄 양쪽, 원인 모름. 3분 기준이라 조치는 없었음). (3) "써봄 첫째 주소 응답 없음, 둘째 주소 200 → 정상으로 봄" 다섯 번(12-02에 고친 것이 실제로 먹음). (4) 12-02 16:42에 watchdog이 "WSL 응답 없음(60초)"로 다시 켜기를 시도했는데, 그때는 WSL 디스크를 D로 옮기던 중이었다(끄라고 안내했지만 적용되지 않은 채 진행. 탈은 없었음). → WSL 디스크를 만지는 작업 전에는 `schtasks /change /tn "infra watchdog" /disable`이 됐는지 결과를 꼭 확인할 것.
- **watchdog 보강(12-03, monitor. main `c408a10`) 실제 노트북에 적용·확인**: 사용자가 `git pull` 뒤 2분쯤에 확인. `laptop_watchdog_wsl_state 1`(켜져 있는지 묻기가 이 노트북에서 됨), `wsl_ok 1`, `paused 0`. `host.prom`: 디스크 C 50.3GB·D 793GB 여유(읽는 방법 dir, 기준 C 15·D 30GiB, low 0), 연결기 PID 파일 둘 다 있음·살아 있음 1, `Aside.exe` 19·`aside-daemon.exe` 1, Aside 자동 켜기 0(꺼 둠). 멈춤 표시는 `C:\ProgramData\infra-deploy\watchdog.pause`. 아직 못 본 것: WSL 꺼짐에서 켜기, 켜기 실패 때 간격 늘리기, 디스크 기준 아래 로그(시험 36개로만 확인).
- **써봄 첫 완전 자동 배포 성공(12-03 09:18~09:26)**: push(`9235605`) → CI #2 → Deploy #4가 사람 손 없이 돎(2분 55초, 경고 0개). 기록: Windows 쪽 응답 OK → "지금 PID 11416" → "작업 끝냄" → 13초 뒤 "새 연결기 PID 19704" → "성공 기록: 9235605". 써봄 메인이 운영 화면으로 새 이미지·연결기 붙음 확인. 이 배포에 써봄 연결기 고침(줄 스레드가 죽으면 프로세스도 끝나 실행기가 다시 켬. 12-02 "실행 중인데 안 붙음"의 원인으로 보는 것)이 들어 있다.
- **infra 자신의 CI/CD(12-03, cicd. main `c0de90a`)**: `.github/workflows/ci.yml`(push·PR에서 GitHub 서버: 배포·받기 시험, OCI 시험, shellcheck·actionlint, watchdog 시험은 windows-latest에서 막지 않는 묶음)와 `deploy.yml`(CI 성공한 main push 또는 수동 → 러너 `infra-laptop`이 `ci-cd/infra-sync.sh`로 노트북 `D:\prod\infra`를 그 커밋으로 빨리 감기. 비밀값 없음, 파일 받기까지만, `laptop/**/*.cmd`가 바뀌면 `watchdog.pause`를 세우고 회차가 끝난 직후 받음). 실제 확인: CI #1 성공(4분 49초. watchdog Windows 시험만 실패 → monitor가 날짜 꼴·기다림 시간을 고침, 다음 CI에서 다시 봄), 사용자가 러너 `infra-laptop` 등록(RUNNER 11번, 서비스 조건 확인 `git-OK`·`flag-OK`), Deploy #2 dry_run 27초·Deploy #3 실제 29초로 `c408a10 → c0de90a` 반영. **자동 켜기는 저장소 변수 `INFRA_CD_ENABLED=1`**(사용자가 만듦. 켰는지는 사용자 답 확인). 되돌리기: Deploy의 `rollback_to` 또는 노트북에서 `git reset --keep refs/infra-deploy/prev`.
- 루다 연결 상태 주소(12-03, import-auto `5b09bfd`): `http://127.0.0.1:8100/api/agent/status.txt`, 첫 줄 `붙음 연결기수 마지막응답뒤초 진행중작업수`. `laptop/config.cmd`의 `RUDA_AGENT_STATUS` 기본값으로 넣음(monitor `80cf25c`). 지표 `laptop_agent_connected`·`laptop_agent_last_seen_seconds`·`laptop_agent_busy_jobs`·`laptop_agent_logged_out_services`. 붙음 0이 3분 이어지면 로그만(자동 조치는 사용자 승인 뒤).
- **infra 첫 완전 자동 반영(12-03, 사용자가 `INFRA_CD_ENABLED=1`을 만든 뒤)**: push `41972d7` → CI #2 성공(4분 47초, Windows watchdog 시험도 오류 표시 없이 끝남) → Deploy #4가 스스로 시작해 34초에 `c0de90a → 41972d7` 반영. 노트북에서 `laptop_agent_connected{app="ruda"} 1`·`last_seen 0`·`busy_jobs 0` 확인(사용자). 이제 infra는 push만 하면 된다(push 전 사용자 승인은 그대로).
- 써봄 연결 상태 주소(12-03, blog-auto `f6f803c`): `/health/agent.txt`, 숫자 다섯(다섯째 = 로그인 풀린 서비스 수), 바깥에서는 404. `laptop/config.cmd`에 `SSEOBOM_AGENT_STATUS`(Tailscale 주소 먼저)·`_ALT`(127.0.0.1)로 넣음. push `7ea50de` → CI #3 → Deploy #5(41초) 자동 반영 뒤 노트북 `host.prom`에서 써봄 `connected 1`·`last_seen 0`·`busy_jobs 0`·`logged_out_services 0` 확인(사용자). 서버 응답 실물 `1 1 0 0 0`. 로그인 풀림(다섯째 1 이상)을 로그·알림으로 올릴지는 아직 안 정함.
- 앱 쪽 부탁(끝): 써봄 메인 제안은 `/health/agent.txt`(바깥에서 안 닿음), 숫자 다섯(다섯째 = 로그인 풀린 서비스 수). 사용자 확인 뒤 만든다고 함. 루다·써봄 메인에 "연결 상태를 로그인 없이 알려 주는 주소"(`/api/agent/status.txt`, 첫 줄 `붙음 연결기수 마지막응답뒤초 진행중작업수`). 받으면 `laptop/config.cmd`의 `RUDA_AGENT_STATUS`·`SSEOBOM_AGENT_STATUS`에 넣는다.
- OCI: 12-03부터 작은 크기(1 OCPU/6GB)도 같이 시도(노트북 `sizes.conf`). 만들기 요청을 연달아 보내면 429가 나서 크기 사이 간격을 스스로 찾게 함.
- OCI 간격(12-03 오후): 크기 사이 간격이 **90초**로 자리 잡음(`gap.json`. 60·80초는 429). 12-04 10:52까지 자리 없음(2/12·1/6 모두). 12-03 16:11에 한 번 `문제:`(OCI 주소 이름 풀기 실패, 그 회차만 네트워크가 잠깐 끊긴 것으로 봄. 다음 회차부터 정상).
- **새 앱 My GPT(12-03, `oldcozy/my-gpt` 비공개, 앱 세션 `D:\dev\my-gpt`)**: Seul·본인용 휴대폰 대화 앱. 회사 Business 좌석의 Codex App Server를 컨테이너 안에서 씀(API 키 없음). 노트북 `D:\prod\my-gpt`, 컨테이너 `my-gpt`, `127.0.0.1:8200`, 볼륨 `my-gpt_mygpt_data`.
  - 자동 배포: 틀 `ci-cd/templates/my-gpt/`, 러너 `mygpt-laptop`(RUNNER 12번). 비공개라 `DEPLOY_SRC_DIR`(러너가 받은 폴더에서 가져옴). 첫 Deploy는 403(토큰 Repository access가 my-gpt였음 → 사용자가 infra로 고침) → 다시 돌려 성공, `/health` `{"ok":true}`. 계정 만들기·서버 코덱스 로그인은 사용자가 끝냄.
  - watchdog: 8200 실패면 그 컨테이너만 다시 띄움(WSL 다시 켜기에는 안 넣음). 다시 띄울 때 빌드하지 않음(`app-up.sh`, `--no-build`, 이미지 없으면 그만둠. `2620117`) — 처음에 watchdog이 폴더를 보자마자 빌드해 버렸던 것을 고침. CI #5·Deploy #7 자동 반영 확인.
  - **바깥 공개(12-03 13:50쯤)**: `https://mygpt.oldcozy.com`. Cloudflare Access 앱 `mygpt`(정책은 써봄과 같은 "허용 2명", 로그인 유지 **1개월** — 루다·써봄과 같게 맞춤), 터널 `mygpt-laptop` → `http://my-gpt:8200`(DNS 자동). 노트북 `.env`에 `COMPOSE_PROFILES=tunnel`·`CLOUDFLARE_TUNNEL_TOKEN`(사용자가 넣음), `cloudflared` 컨테이너 Up. 바깥에서 열면 Access 로그인으로 302 확인(앱까지 안 감). 휴대폰 실제 확인은 사용자.
  - 남은 것: "홈 화면에 추가" 아이콘이 Access에 막히면 루다 `ruda-public`처럼 manifest·아이콘만 Bypass. 바깥 주소 Blackbox 감시(monitor, OCI 뒤). DB 백업(구조 바뀔 때 `mygpt.db`만). 대화 중 배포되면 답이 끊김(바쁨 확인 명령 없음).
- **루다 연결 끊김(12-03 13:54~15:42) → 연결기 주소를 Tailscale 먼저로**: 루다 연결기가 1~2분마다 timed out·10053·10054(작업 82가 '확인 필요'로 묶임). 노트북 측정: 메모리·CPU 여유 있음(WSL 4GB 중 2.4GB 남음). Windows 쪽 `127.0.0.1:8100`만 10~20초 묶음으로 실패(curl 56)하고 같은 순간 WSL 안은 200, 루다·써봄·My GPT가 같은 순간에 같이 실패 → **Windows→WSL 중계(virtioproxy) 끊김**. 같은 순간 Tailscale `100.118.184.104:8100`은 200(lo 000 / ts 200). `virtioproxy`는 써봄이 와이파이 큰 HTTPS 패킷 문제로 넣은 것이라 그대로 둠. 조치: 루다 연결기 `AGENT_SERVER=http://100.118.184.104:8100,http://127.0.0.1:8100`(연결 오류·시간 초과면 다음 주소) + 작업 받기 대답 잃어도 다시 받기(claim_token), 15:42 새 연결기 시작(PID 23484). infra watchdog 루다 확인 주소도 같은 순서(`651034f`). **1분 깜빡임의 정체도 이 중계 끊김으로 본다.**
  - 알게 된 것: 이 노트북에서 `schtasks /run /tn "import-auto 연결기"`가 SUCCESS인데 창이 안 떴다(사용자가 `start "루다 연결기" /min D:\prod\ruda\scripts\server\run_agent.cmd`로 직접 띄움). 보이지 않는 연결기가 하나 더 돌았을 수 있음 → `tasklist /fi "imagename eq python.exe" /v`로 확인할 것. 배포의 `AGENT_RESTART=task`(작업 켜기) 갈래도 같은 영향을 받을 수 있다.
- 아직 모르는 것: 1분짜리 깜빡임의 원인(12-03부터 실패 때 curl 오류 코드·걸린 시간·WSL 안 응답을 로그에 남김). `D:\wsl-backup\ext4.vhdx`(31GB 복사본)를 언제 지울지.
- 배운 것·고칠 것: (1)(끝) 빌드 전에 디스크 여유 확인 (2)(끝) 빌드를 한 서비스씩 (3)(아직) 디스크 남은 공간을 감시·알림에 넣기 (4) 배포가 죽으면 `deploying` 표시가 남아 watchdog이 30분 쉰다 → WSL 자체가 꺼진 경우는 표시가 있어도 살리게 할지 (5) 첫 배포를 "바로" 하기 전에 메모리·디스크 여유를 메인이 따져 보지 않았다.

## 지금 상태 (2026-12-02)

### 자동 배포(ci-cd) — 루다에서 돌고 있음
- 루다(`oldcozy/import-auto`)에 push(main) → CI(GitHub 서버) → 통과하면 노트북 러너 `ruda-laptop`이 이 저장소 `ci-cd/deploy.sh`를 받아 배포.
- 노트북 러너: WSL `~/actions-runner/ruda`, systemd 서비스(enabled), 2026-12-01 등록. 설치하며 겪은 것은 `ci-cd/RUNNER.md`에 반영.
- 이 저장소는 **비공개**(사용자는 공개라고 답했지만 실제는 비공개). 루다 저장소에 비밀값 `INFRA_READ_TOKEN`(infra 읽기 전용, 사용자가 만듦)을 넣어 받는다. 토큰 만료일은 사용자만 안다 → 만료되면 Deploy가 '공통 배포 스크립트 받기'에서 `Repository not found`로 실패한다.
- 루다 GitHub 설정: 포크 PR은 모든 외부 기여자 승인 필요, 워크플로 권한 읽기 전용.
- 배포 기록: #1 성공(워크플로만), #2~#4 '연결기 재시작 실패'(서버 배포는 됨, 아래), #5 성공(문서만). #6 성공, #7 성공(`scripts/pdd_jobs.py`가 바뀌어 연결기 재시작까지 돎).

### 연결기 재시작 — 고쳤고 실제 배포에서 확인됨(12-02 Deploy #7)
- 실패 원인 셋(모두 Deploy 로그로 확인):
  1. 노트북에서 PowerShell·wmic으로 프로세스 목록을 못 읽음 → PID 파일 방식으로 바꿈.
  2. 러너에서 `%LOCALAPPDATA%`가 안 풀림 → 고정 경로 `C:\ProgramData\infra-deploy\ruda-agent.pid`(WSL `/mnt/c/ProgramData/infra-deploy/ruda-agent.pid`).
  3. 루다 작업 "import-auto 연결기"는 `start`로 cmd 반복 창만 띄우고 끝남(상태 늘 '준비') → 작업 끄기는 소용없고 켜기는 창을 하나 더 만듦.
     → 지금은 PID의 python만 끄고, 반복 창이 30초 뒤 다시 켠 새 PID를 확인. 반복 창이 없을 때만 작업 켜기(6eb35d0).
- 루다 쪽 짝: `scripts/agent.py`가 시작할 때 PID를 쓰고, 파일의 PID가 바뀌면 물러남(끝 코드 3). `run_agent.cmd`는 끝 코드 3이면 반복을 끝냄.
- 2026-12-02 사용자가 노트북을 재부팅해 겹친 옛 연결기를 정리함. PID 파일에 번호가 적힌 것 확인(17588).
- **실제 확인(12-02 Deploy #7, 13:42)**: 로그에 "연결기 프로세스 끔: PID 9480" → 36초 뒤 "새 연결기 PID 21588(반복 창이 다시 켬)" → "배포 끝 (경고 0개)". 새 방식이 실제 노트북에서 돈다. 반복 창이 없어서 작업을 켜는 갈래는 아직 실제로 못 봤다(시험 23만).
- 시험: `wsl -d Ubuntu --cd /mnt/d/dev/infra --exec sh ci-cd/tests/deploy_test.sh` → 통과 38.

### 감시(monitor) — 만들어 두고 OCI 서버를 기다리는 중
- OCI 계정: 사용자 가입(2026-12-01), 홈 지역 **일본 도쿄**(못 바꿈, 가입 때 한국 지역이 목록에 없었음), 2단계 인증 앱 등록.
- 무료 ARM(VM.Standard.A1.Flex)이 도쿄에서 계속 **Out of capacity**(12-01 여러 번, 12-02 아침 2번. 2 OCPU/12GB도 1 OCPU/6GB도). 아무것도 안 만들어짐.
- 만들 때 설정: 이름 `infra-monitor`, Canonical Ubuntu 24.04, A1.Flex, 새 VCN, SSH 공개 키 붙여 넣기(개인 키는 회사 PC `C:\Users\jy.ahn\.ssh\oci-infra.key`, 공개 키는 `.pub`). 새 VCN이라 만들기 화면에서 Public IPv4를 못 켠다 → 만든 뒤 붙인다.
- 사용자 결정: Always Free만. 유료 전환(Pay As You Go)은 되돌릴 수 없어 보류.
- **무료 한도는 2 OCPU/12GB다**(Oracle 공식 문서 "Always Free Resources" 2026-12-02 확인: 월 1,500 OCPU시간·9,000GB시간, 홈 지역에서만). 콘솔은 4 OCPU까지 올려 주지만 넘는 만큼은 체험 크레딧에서 나가고, 체험이 끝날 때 2/12를 넘으면 A1이 꺼졌다가 지워질 수 있다. 사용자 뜻은 "무료 한도 안에서 가장 큰 것" → **2 OCPU/12GB**로 잡는다(12-02 오전에는 4/24로 눌렀으나 하나도 안 만들어짐). 자리 확인은 infra 메인 세션이 수시로 한다.
- 12-02 해 본 것: 회사 PC **크롬**(사용자가 OCI 콘솔 로그인)에서 만들기 확인 화면을 띄워 두고 infra 메인 세션이 5분마다 Create를 눌렀다. 설정: `infra-monitor`, Canonical Ubuntu 24.04, A1.Flex 4 OCPU/24GB, 새 VCN·공용 서브넷(기본값), SSH 공개 키 붙여 넣음, 부트 볼륨 기본(46.6GB). 약 1시간 동안 12번 모두 Out of capacity. **콘솔 로그인은 약 1시간 뒤 풀렸다**(로그인 화면으로 넘어가 멈춤). 아무것도 안 만들어짐.
- 알게 된 것: 페이지 안 스크립트로 자동으로 누르는 방식은 크롬 창이 화면에 안 보이면 요청이 안 나간다(쓰지 말 것). 브라우저 방식은 로그인이 1시간쯤이라 사람이 없을 때는 못 쓴다.
- VCN: 시도하다가 `vcn-20261202-0930`이 2개 생겼었다. 서브넷 없는 빈 것(01:04 UTC 생성)은 사용자 승인으로 지웠고, 남은 하나(00:45 UTC 생성, 공용 서브넷 `subnet-20261202-0930` 10.0.0.0/24)를 쓴다. 만들기 화면에서 "기존 VCN·기존 서브넷"을 고르면 공인 IPv4 자동 배정이 켜진다.
- 브라우저로 다시 걸 때 주의: 만들기 화면이 저절로 새로 고쳐져 기본값(E2.1.Micro, 새 VCN, 키 자동 생성)으로 돌아갈 수 있다. 누르기 전에 확인 화면이 "2 core OCPU, 12 GB"인지 매번 본다.
- 로그인 없이 계속 돌리는 길(12-02 만듦): `laptop/oci-retry/`. 서버 노트북 WSL에서 API 키로 5분마다 시도(systemd 타이머), 잡히면 멈춤. **12-02 14:22 사용자가 노트북에 걸었다**(API 키는 노트북 WSL `~/.oci`, 첫 시도 "자리 없음" 정상). 회사 PC 크롬 재시도는 그만둠(겹치면 "Too many requests" 429). 결과 보기: 노트북 cmd `wsl -d Ubuntu --exec sh -c "tail -n 5 ~/.local/state/infra-oci/retry.log"`. 회사 PC `%LOCALAPPDATA%\infra-oci\venv`는 시험용.
- 잡히면: 공인 IP 붙이기 → `monitor/SETUP.md` 순서로 monitor 담당이 Grafana·Prometheus·Blackbox를 올린다.

### 노트북(laptop) — watchdog 설치함(12-02), 수집기는 아직
- **watchdog 하나로 합침(2026-12-02 오후 3시쯤, 사용자가 노트북에서)**: 옛 "WSL 시작"(써봄 `watchdog.ps1`, 로그인 때+5분마다)은 꺼 둠(지우지 않음). 새 작업 "infra 안쪽 확인"·"infra watchdog"·"infra 메모리·연결기" 등록, 첫 결과 정상(8100·8000 200, `laptop_watchdog_wsl_ok 1`, 연결기 둘 다 1, 다시 켠 횟수 0). 하루쯤 지켜보기: `type "%LOCALAPPDATA%\infra-watchdog\watchdog.log"`(일이 있을 때만 생김), `type C:\ProgramData\infra-metrics\watchdog.prom`. 되돌리기는 `laptop/watchdog/README.md`.
- (끝, 12-06 알림 → 써봄 b745c1a로 SERVER_SETUP 2절·STATUS 고침. 10절은 12-02에 이미 고쳐 있었음) 써봄 메인 세션에 알릴 것: watchdog은 infra로 옮겼고 "WSL 시작" 작업은 꺼 둠 → 써봄 문서(SERVER_SETUP)의 watchdog 설명을 infra `laptop/watchdog`로 바꿔 달라.
- 사용자가 바라는 것(12-02): Aside 프로그램이 꺼졌을 때 다시 켜기, 연결기(에이전트)가 불필요하게 여러 개 떴을 때 정리. 지금 watchdog에는 없다(연결기는 "하나도 없으면 켠다"만). 모델이 아니라 watchdog 규칙으로 넣기로 얘기함. 겹침은 먼저 숫자만 내고 알림 → 믿을 만하면 자동 정리. 노트북에서 Aside 실행 파일 이름·켜는 방법 확인이 먼저. monitor 담당 몫, 사용자 진행 승인은 아직.
- 수집기(windows_exporter)·안쪽 확인은 OCI 서버가 생긴 뒤.

## 다음 할 일 (2026-12-04 금요일 오후 기준, 주말은 집 개발 PC에서 이어 감. 작업 끝마다 여기를 최신으로 고치고 push한다)
12-04 회사에서 한 것: 써봄 연결기 두 주소 적용 확인(1번), 써봄 워커 Claude 토큰 있음 확인(값은 안 봄, `claude` 2.1.332), OCI 상태 확인(아래 5번), 12-03 밤 PC를 못 끈 이유 정리(끄기 요청이 infra까지 안 옴 + 써봄 확인 중 크롬 확장 끊김 + 회사 PC 잠듦 → 퇴근 전 손작업 끝내기, 끄기는 infra에 직접 부탁).
기다리는 것(12-04 퇴근 때 답 없음): (가) (사진만은 끝, 12-06 peak 316MB. 4K 변환은 아래 2번) 써봄 클립 메모리 로그 — 사용자에게 노트북 cmd 명령 `wsl -d Ubuntu --cd /mnt/d/prod/app --exec sh -c "docker compose logs worker --since 48h | grep -a -i 'clip render' | tail -n 10"`을 드림. 결과(걸린 시간·영상 길이·`ffmpeg peak NMB`)를 받으면 써봄 세션("써봄 서버(회사)")에 전달, 워커 한도 1GB·WSL 4GB에 비춰 판단. 줄이 없으면 `clip`으로 넓혀 다시. (나) (끝, 12-06 써봄 답) 연결기는 시작할 때 주소를 찍지 않고 넘어갈 때만 "N번째 연결 오류 · N+1번째 주소로 보냄"을 남긴다 → 기록으로는 확인 불가, 12-04 쉼표 목록으로 붙은 것으로 간접 확인. 시작 기록에 "주소 2개"를 남기는 일은 써봄 STATUS 다음 후보. **12-06 집에서 다시 봄**: `clip`으로 96시간 넓혀도 워커 로그에 한 줄도 없음 → 금요일 뒤 영상 만든 일 없음(또는 배포로 컨테이너가 새로 떠 옛 로그가 사라짐). 숫자가 없어 판단 보류, 써봄에서 영상을 한 번 만들면 다시 봄. 써봄 agent.txt `1 1 4 0 0`(Tailscale로 이 PC에서 봄, 붙어 있음).
진행 중(다른 세션 몫, infra는 결과 확인):
1. (끝, 12-04 아침) 써봄 연결기 두 번째 주소: 코드는 써봄 Deploy 9(`925bb2c`, 체험단 claim request_id)·10(`ec93920`, 후기 claim)으로 12-03 반영. 12-04 사용자가 노트북 `D:\prod\app\.env` 30번째 줄을 `TRIAL_AGENT_API_BASE=http://100.118.184.104:8000,http://127.0.0.1:8000`으로 바꾸고 `schtasks /end`·`/run "blog-auto 체험단 연결기"`(둘 다 성공, 써봄은 schtasks로 잘 뜸) → agent.txt `1 1 0 0 0` 붙음 확인. 이제 루다·써봄 연결기 둘 다 Tailscale 먼저, 127.0.0.1 둘째. 새 연결기 시작 기록의 주소 줄은 아직 못 봄(써봄 세션에 부탁).
2. 써봄 클립 기능(12-03 16:46 Deploy 8, 이미지 약 2.8GB, ffmpeg·Claude Code CLI): 디스크는 충분. 12-04 워커에 Claude 토큰 있음 확인. 메모리(WSL 4GB, 12-03 남은 것 약 2.4GB)는 영상 만들기 로그의 `ffmpeg peak`로 봄(위 "기다리는 것" 가) → 모자라면 `.wslconfig` memory 올릴지 정함(노트북 12GB). 써봄 체험단은 12-03 15:41부터 잠시 멈춤. **12-06 클립 5단계 반영**(`2d25c16`, DB 0038, Deploy 성공 07:14Z): 휴대폰 영상 변환(앞 60초, 1080 폭 H.264 30fps, HDR→SDR). 로그 `clip media converted in Ns (..., hdr yes|no, ffmpeg peak NMB)`. 집 시험 720p 2초 약 340MB, 실제 4K HDR은 아직 안 잼 → 워커 1GB 한도에 가장 걸리기 쉬운 경우. 사용자가 휴대폰 영상으로 처음 만들면 써봄이 알림 → peak 보고 워커 1GB·WSL 4GB 올릴지 정함. 써봄 세션은 서버 로그를 못 봄 → 알림이 오면 infra가 사용자에게 노트북 cmd 명령을 드림: `wsl -d Ubuntu --cd /mnt/d/prod/app --exec sh -c "docker compose logs worker --since 24h | grep -a -E 'clip (media converted|render finished)|Killed' | tail -n 10; docker inspect -f 'restart={{.RestartCount}} oom={{.State.OOMKilled}} started={{.State.StartedAt}}' $(docker compose ps -q worker); free -m | head -2"`. 700MB 넘거나 oom=true면 한도 논의. **12-06 첫 실측(사진만, clip-8 07:36Z)**: `render finished in 29s`, 25.5초 shorts, `ffmpeg peak 316MB`, worker restart=0·oom=false, WSL available 2405MB/3915MB → 한도 그대로. 휴대폰 영상 변환 첫 실측(clip-9 07:39Z, 3개): 3.8~6.9초 영상 4~10초에 변환, 모두 `1080x1920, hdr no, ffmpeg peak 327MB`, restart=0·oom=false, WSL available 2234MB → 한도 그대로. 써봄 확인(코드): `1080x1920`은 변환 결과 크기(원본 모름). peak는 `getrusage(RUSAGE_CHILDREN).ru_maxrss` = 워커가 켜진 뒤 끝난 자식 프로세스 전체 중 최대값(썸네일·ffprobe·claude -p 포함) → 그 작업 하나의 값이 아니고 "어떤 자식도 327MB를 안 넘음"이라는 상한만 맞음(render 316MB도 같음). 써봄 클립 담당이 ffmpeg마다 `os.wait4`로 따로 재고 원본 해상도·fps·코덱을 로그에 남기도록 고치는 중(6단계보다 먼저 커밋). **반영되면 4K HDR로 다시 잰다.** 영상 장면 포함 첫 render(clip-9 07:45Z): `1 video scene(s), 23.5s, 23s 걸림, peak 432MB`(앞선 0장면 render는 327MB → 최대값이 올랐으니 432MB는 이 render 값), restart=0·oom=false, WSL available 2396MB → 한도 그대로. 장면이 늘면 더 오를 수 있음. **측정 고침 반영(써봄 `ae9c744`, 12-06 Deploy 성공)**: 이제 peak = 그 작업 ffmpeg 하나의 값(`os.wait4`), 변환 로그에 원본 해상도(src WxH → 결과). 써봄 클립 담당 측정: 4K HDR 변환 693MB → 고침으로 491MB(6단계와 함께 올릴 예정). 워커 1GB는 컨테이너 전체 한도라 ffmpeg + 워커 파이썬 + claude -p가 겹치면 합이 문제였으나, 써봄 확인(worker.py:1128~): 워커는 한 번에 한 작업만(변환·render·대본·초안이 동시에 안 돔) → 합계 = 워커 파이썬 상주분 + ffmpeg 하나. 다음 실측 때 `docker stats --no-stream`으로 합계도 본다. **클립 6단계 반영(써봄 `2521653`, 12-06 Deploy 성공 4분52초, 새 이미지)**: 목소리 맞추기에 faster-whisper(기본 `base`, CPU int8, 따로 띄운 프로세스라 끝나면 메모리 사라짐, ffmpeg와 차례로) — 모델은 처음 쓸 때 업로드 볼륨 `models/whisper/`에 받음(인터넷 한 번). 4K HDR 변환 693→491MB 고침 포함. 집 견본(14장면 중 영상 6) render peak: 효과 없음 349·담백 509·보통 520·강하게+필름 581MB. 다음 영상 때 실측 + docker stats. **새 측정 첫 값(12-06 11:53Z clip-9)**: `3 video scene(s), 26.5s, 58s, peak 539MB`. 12-06 컨테이너 합계 약 740MB(써봄 worker 201MiB/1GiB), WSL available 2441MB, Windows vmmemWSL 3463MB. **GPU(써봄 목소리 모델 CosyVoice2 검토)**: GTX 1050 4GB, 드라이버 526.98(CUDA 12.0까지). WSL 안 nvidia-smi 됨, Docker `--gpus all`은 `no known GPU vendor found`(NVIDIA Container Toolkit 없음). 쓰려면 toolkit 설치·Docker 설정·WSL 메모리 조정이 필요(사용자 승인, infra 몫). 시험 이미지 `nvidia/cuda:12.6.0-base-ubuntu22.04`(약 100MB)가 노트북에 남음. **12-07~08 실측(clip-12·13)**: 변환 src 1080x1920 30fps h264 SDR 277MB, render 1장면 344·514·525MB(shorts·shorts·story), 0장면 story 447MB → 최대 525MB, 한도 그대로. 4K HDR 원본 실측은 아직 없음, restart/oom은 이번엔 안 봄. 12-08 써봄 세션에 전달.
지켜볼 것:
3. watchdog 기록(`%LOCALAPPDATA%\infra-watchdog\watchdog.log`): 루다 확인 주소를 Tailscale 먼저로 바꾼 뒤(`651034f`, 12-03 Deploy #9 반영) 끊김 줄이 줄었는지.
4. 루다 연결기 새 주소 순서로 작업이 안 끊기는지(루다 세션).
기다림:
5. OCI: 노트북 타이머가 5분마다 2/12·1/6 시도(간격 90초). 사용자가 보류. 12-08 13:27까지 자리 없음(2/12·1/6 모두)(확인 명령은 `laptop/oci-retry/README.md`). "만들어짐"이 나오면 `monitor/SETUP.md`(monitor 담당). 오래 걸리면 E2.1.Micro(1GB)에 가볍게 먼저 올리는 안을 다시 정함. 12-03 후기 조사: 도쿄 성공 사례는 PAYG 전환을 같이 한 1건뿐. 12-05~06에 `문제: ... Failed to resolve iaas.ap-tokyo-1.oraclecloud.com`(WSL 안 이름 찾기 실패)이 3번 있었으나 다음 회차에는 정상으로 돌아옴. 12-06 14:04 뒤로는 없음(12-08 확인). 자주 나면 WSL DNS를 본다. **12-08 사용자 결정: ARM 시도는 그대로 두고 E2.1.Micro(1GB, 무료)에 감시를 먼저 올림** → monitor Orca 작업자에게 1GB용 설정·SETUP·만들기 방법 제안을 맡김(브랜치 `oldcozy/monitor`, 12-08 준비 끝·main 합침(`7975397`): `monitor/docker-compose.micro.yml`(`.env`의 `COMPOSE_FILE` 한 줄로 켬), `monitor/SETUP.md` M0~M8. 다음: 사용자가 OCI 콘솔에서 **`infra-monitor-micro`**(이름 꼭 이것, `infra-monitor`면 ARM 타이머가 멈춤)·E2.1.Micro·x86 Ubuntu 24.04·기존 VCN/서브넷·부트 기본 크기로 만들기(M0) → M1~M8. 옮길 때 데이터는 버리기, 설정은 scp로(둘 다 추천, 사용자 확정 전). 서버 만들기·콘솔 로그인·Tailscale 키는 사용자.
나중:
6. 알림 채널 정하기(로그인 풀림·디스크 부족 등).
   - 로그 모으기(Loki + 노트북 수집기 Alloy 등)는 ARM 서버(24GB)가 잡힌 뒤에 넣을지 정함(12-08 사용자). Micro 1GB에는 넣지 않음. 그때까지 로그는 노트북에서 `docker compose logs`로 봄.
7. watchdog 자동 조치: Aside 꺼짐 다시 켜기, 연결기 겹침 정리(사용자 승인 뒤, monitor). 참고: 이 노트북에서 `schtasks /run /tn "import-auto 연결기"`는 SUCCESS인데 아무것도 안 떴다.
8. My GPT: DB 백업, 코덱스 로그인 상태 주소, 진행 중 대화 수(배포가 대화 안 끊게) — my-gpt 세션에 부탁. 바깥 주소 Blackbox 감시는 OCI 뒤.
9. 노트북 정리: `D:\wsl-backup`(31GB) 삭제(사용자 승인), 옛 Docker 이미지 정리.
10. (끝, 12-06) infra 손질: CLAUDE.md 공개·메인 문장 고침. 액션을 node24 v7로(checkout·setup-python·setup-node, cicd `7cd17b7`), `app_up_test.sh`를 CI tests에(`eaeb57a`). 노트북 러너 넷 다 2.338.2(필요 2.327.1↑, 배포 로그로 확인). 앱 틀 6개도 12-06 세 앱에 들어감(각 앱 메인이 사용자 승인으로 push, CI·Deploy 모두 성공): 루다 `19818b2`, 써봄 `8e5d953`(빌드·연결기 재시작 없음), My GPT `8609267`. 남은 것: monitor가 `laptop/watchdog/README.md` 113줄 루다 status.txt "숫자 넷"→"다섯"(루다 `04e9b8f`부터 다섯째 = 로그인 풀린 서비스 수. 코드는 이미 다섯까지 읽음).
11. 행사 뒤 import-auto를 비공개로 돌리면 노트북 WSL git 인증(`DEPLOY_GIT: git.exe` 또는 `DEPLOY_SRC_DIR`) — `ci-cd/RUNNER.md` 9번.

## 노트북에서 알게 된 것
- 세션끼리 메시지(12-06): bypass 세션은 bypass가 아닌 세션(infra는 auto)에서 온 메시지를 붙잡아 사용자 확인을 기다린다. 받는 세션에서 `/config` → "Messages from your other sessions" = accept(`crossSessionInbound`, PC별 사용자 설정)로 없앤다. 집 PC 루다·My GPT는 12-06 바꿈, 회사 PC는 따로 해야 함. 앱 push 허락은 그 앱 창에서 직접 받아야 한다(다른 세션이 전한 허락으로는 안 올림).
- 재부팅하면 자동 로그인 → WSL·컨테이너·러너 → 연결기가 사람 손 없이 뜬다. **에이셉 로그인은 풀리고**(Aside에서 다시 로그인) 핀둬둬는 유지된다.
- WSL 사용자 `young`의 sudo 비밀번호를 사용자가 모른다 → 관리자 일은 cmd에서 `wsl -d Ubuntu -u root ...`.
- cmd에서 `wsl -- sh -c "... $( ) ..."`는 `$( )`가 바깥에서 먼저 풀린다 → `wsl --exec`.
- 떠 있는 PowerShell 창은 써봄 연결기다(닫으면 안 됨). 루다 연결기는 최소화된 cmd 창.

## 2026-12-01 시작
- 저장소를 만들고 cicd·monitor 에이전트를 띄움. 할 일은 docs/tasks/.
