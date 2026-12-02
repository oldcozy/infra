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
3. `laptop/`: windows_exporter 설치(winget 또는 MSI, textfile collector 켜기) 안내, **안쪽 확인**(1분마다 cmd로 `127.0.0.1:8100/api/health`, `127.0.0.1:8000/health` → textfile `.prom`: up 여부·응답 시간), 작업 스케줄러 등록 명령, 방화벽 규칙 명령.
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
- [ ] 고칠 것: `install-tasks.cmd`가 `chcp 65001`을 하고 되돌리지 않아, 돌린 cmd 창의 Windows 메시지가 영어로 바뀐다(12-02 노트북에서 봄. 한글 `findstr`이 안 걸림).
- [ ] 넣을 것(사용자 바람, 승인 전): Aside 꺼짐 → 다시 켜기, 연결기 겹침 → 숫자 내기·정리. `docs/HANDOFF.md` 참고.
- [ ] 실제 OCI에서 확인(사용자). cicd와 약속: 배포 중 표시 파일·busy-count.sh(`laptop/watchdog/README.md` 끝)

## 끝났다고 볼 증거
- compose·prometheus 설정 문법 확인 결과(가능한 만큼), 대시보드 JSON 유효.
- SETUP.md·laptop 안내에 사용자가 할 일이 순서대로.
- 실제 OCI·노트북 확인은 안 됨을 보고에 적는다.
