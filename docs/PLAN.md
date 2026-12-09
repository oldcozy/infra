# 계획 (2026-12-01)

## 지금 (바꾸기 전)
- 서버 노트북(집, Windows, 램 12GB): WSL(Ubuntu, virtioproxy) 안 Docker에 루다(프런트 3100·백엔드 8100·cloudflared)와 써봄(3000·8000·worker·postgres·cloudflared).
- Windows 쪽: Aside(핀둬둬·에이셉·무신사 로그인), 루다 연결기(작업 스케줄러 "import-auto 연결기"), 써봄 연결기("blog-auto 체험단 연결기"), DB 백업, 써봄 watchdog(5분마다).
- 바깥 접속: 앱마다 Cloudflare Tunnel + Access(메일 인증). 노트북 Tailscale은 관리·비상용.
- 배포: 개발 PC(회사·집)에서 push → 크롬 원격 데스크톱 → 명령 복붙(루다 `scripts/server/setup.sh`, 써봄 `scripts/server/deploy.ps1`).
- 메모리(2026-12-01 잼): 남은 메모리 쉴 때 3.3GB, Aside 일할 때 3.0GB. Aside 약 1.8GB, WSL 1.2GB(루다 0.2GB, 써봄 0.4GB).

## 그림
```
 회사 PC ─┐               GitHub (import-auto, blog-auto, infra)
 집 PC  ──┴─ git push ──▶  ① CI: GitHub 서버에서 테스트
                            │ 통과
                            ▼ ② 배포 지시 (노트북 러너가 먼저 붙어 기다림, 노트북 문 안 열림)
┌──────────── 서버 노트북 ─────────────────────────────────────┐
│ WSL: GitHub 러너(앱 저장소마다 등록, 같은 방식) → deploy.sh     │
│      진행 중 Aside 작업 대기 → git pull → compose 빌드·재시작    │
│      → health 확인 → (scripts 바뀌면) Windows 연결기 재시작      │
│ Windows: Aside, 연결기들, watchdog(하나), windows_exporter ◀──┐ │
└──────────────────────────────────────────────────────────────┼─┘
                                         ③ Tailscale(pull)      │
┌──── OCI Always Free ARM (크레딧 안 씀) ───────────────────────┘
│ Prometheus · Blackbox(④ ruda/sseobom 바깥 주소) · Grafana(Tailscale 안에서 봄)
└────────────────────────────────────────────────────────────
```

## 운영 구조 (2026-12-09 사용자 결정, B안: infra = 관제탑)
```
              infra 메인 (관제탑)
   표준 / 공용 시설(배포·러너·watchdog·감시) / 위험 작업 순서 / 전체 상태판
      ┌──────────┼──────────┐      ↑ 상태 보고(세 줄)
   루다 메인    써봄 메인    My GPT 메인   ← 자기 앱 개발은 스스로 결정
      │           │           │
   개발 작업자(앞으로 클라우드 세션)
```
- infra는 앱보다 위에서 **규칙과 운영**을 정하고, **앱 개발 결정**은 각 앱 메인이 한다. infra는 앱 코드를 고치지 않는다.
- 앱 메인이 따를 것·보고 방법·앱 CLAUDE.md에 넣을 문장: `docs/app-rules.md`.

## 감시할 것
| 무엇 | 어디서 | 오늘(12-01) 겪은 일 |
|---|---|---|
| 노트북 살아 있음 | ③ windows_exporter up | 절전·재부팅 |
| Windows → 127.0.0.1:8100/8000 응답 | 노트북 안쪽 확인(1분) → textfile | WSL 중계(virtioproxy) 꼬임: 8100만 응답 없음, `wsl --shutdown`으로 풀림 |
| 연결기 붙어 있음 | 앱 API(나중) | 'PC가 꺼져 있어요' |
| 바깥 주소 | ④ Blackbox (Access 앞이라 302/200) | 터널 끊김 |
| CPU·메모리·디스크 | ③ | 손으로 잰 것 |

## 순서
1. cicd: 루다 CI(테스트) 워크플로 틀 → 루다 메인이 넣음. 러너 설치 안내·deploy.sh → 루다 CD. 잘 되면 써봄 메인에 틀 전달.
2. monitor: OCI compose·Prometheus·Blackbox·대시보드, 노트북 수집기·안쪽 확인, watchdog 하나로 합치기(써봄 watchdog.ps1 참고, 루다 8100 추가).
3. 사용자: OCI 가입·ARM 서버 만들기, Tailscale 로그인, 러너 등록 토큰 입력, 관리자 권한 승인.
