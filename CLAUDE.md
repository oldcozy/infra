# infra (서버 노트북 운영)

루다(`oldcozy/import-auto`)와 써봄(`oldcozy/blog-auto`)이 함께 도는 **집 서버 노트북**의 배포(CI/CD)와 감시(모니터링)를 맡는 저장소다. 앱 코드는 여기 두지 않는다. 사용자는 한 명(관리자)이고, 대화와 문서는 쉬운 한국어로 쓴다.

전체 그림과 정한 것은 `docs/PLAN.md`에 있다. 작업 전에 읽는다.

## 결정사항 (2026-12-01 사용자)
- 배포는 **GitHub Actions**로 한다. CI(테스트)는 GitHub 서버에서, CD(배포)는 서버 노트북 **WSL 안의 자체 러너**가 한다. 지금의 "원격 데스크톱으로 명령 복붙" 배포를 없앤다.
- CI/CD는 앱마다 따로 만들지 않는다. **배포 방식·러너·watchdog은 infra 한 곳**에서 관리하고, 앱 저장소에는 infra가 만든 틀로 워크플로 파일과 앱 전용 설정만 넣는다(각 앱 메인 세션이 넣는다).
- 감시는 **OCI 무료 등급(Always Free) ARM 서버**에 Grafana + Prometheus + Blackbox를 Docker로 직접 올린다. **크레딧이 드는 자원은 만들지 않는다.**
- 노트북 ↔ OCI는 **Tailscale**(노트북은 이미 가입: `desktop-fmb81i0`, 100.118.184.104). Prometheus가 노트북에서 가져온다(pull). 노트북 쪽은 인터넷에 문을 열지 않는다.
- 그라파나 화면은 `monitor.oldcozy.com`(감시 서버의 Cloudflare 터널 `monitor-oci` + Access "허용 2명", 세션 1개월)으로 본다(2026-12-08 사용자 결정, 루다·써봄·My GPT와 같은 방식). Tailscale은 감시 서버 ↔ 노트북 수집 길로만 쓴다. 알림 채널은 나중에 정한다.
- infra 저장소는 **비공개(private)** 다. 앱 저장소(`import-auto`)는 행사 신청 때문에 잠시 공개일 수 있다. 어느 쪽이든 자체 러너가 남의 코드를 돌리지 않게 한다: 배포 워크플로는 `push`(main)와 `workflow_dispatch`만, `pull_request`·`pull_request_target`에는 자체 러너를 쓰지 않는다. 비밀값은 워크플로 로그에 찍지 않는다.

## 지킬 것
- 비밀값(러너 등록 토큰, Tailscale 키, Grafana 관리자 비밀번호, OCI 키, Cloudflare 토큰)은 코드·커밋·채팅에 넣지 않는다. `.env`는 커밋하지 않는다(`.env.example`만).
- 로그인·결제·토큰 입력·OCI 가입·관리자 권한 승인은 사용자가 한다.
- 서버 노트북에서 지우거나 옮기는 것은 사용자가 승인한 정확한 경로만.
- `wsl --shutdown`은 써봄·루다를 함께 끊는다. 이 판단은 watchdog 한 곳에서만 하고, 진행 중 Aside 작업이 있으면 기다리는 규칙을 둔다.
- 앱 저장소(`D:\dev\import-auto`, `D:\dev\blog-auto`)는 여기서 고치지 않는다. 넣을 파일은 `templates/`에 만들고 각 앱 메인에 전달한다.
- push는 사용자에게 묻는다.
- 커밋 제목은 `종류(영역): 한 일`(예: `fix(cicd): ...`). 자세한 규칙은 `.claude/agent-rules.md`의 "커밋·브랜치 규칙".

## 구조
- `ci-cd/`: 러너 설치 안내, 공통 배포 스크립트(`deploy.sh`), 앱 저장소용 워크플로 틀(`templates/`)
- `monitor/`: OCI 감시 서버 `docker-compose.yml`(Grafana·Prometheus·Blackbox), Prometheus 설정, Grafana 대시보드
- `laptop/`: 노트북 쪽 수집기(windows_exporter)·안쪽 확인(8100·8000)·watchdog
- `docs/`: `PLAN.md`(그림·결정), `tasks/`(기능별 할 일), `HANDOFF.md`

## 에이전트 분담 (Orca)
- 메인(조정): `D:\dev\infra`의 infra 메인 세션(회사 PC·집 PC 어디서든 이 폴더 `main`에서 연 세션). 공통 문서·규칙, `main` 합치기. (12-01~02는 루다 메인 세션이 대신 했다.)
- `cicd`: `ci-cd/**`, `docs/tasks/cicd.md`
- `monitor`: `monitor/**`, `laptop/**`, `docs/tasks/monitor.md`
- 정의는 `.claude/agents/`, 규칙은 `.claude/agent-rules.md`.
