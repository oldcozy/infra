# 루다(import-auto)에 넣을 워크플로 (infra가 만든 틀)

루다 메인 세션이 이 두 파일을 **그대로** import-auto 저장소에 넣는다. 고칠 일이 생기면 infra에서 고쳐 다시 전달한다.

| 이 폴더 | import-auto에 넣을 곳 | 하는 일 |
|---|---|---|
| `ci.yml` | `.github/workflows/ci.yml` | push(main)·PR: GitHub 서버에서 백엔드 pytest, 프런트 `npm run typecheck` |
| `deploy.yml` | `.github/workflows/deploy.yml` | CI가 main push에서 성공하면 노트북 러너(`ruda-laptop`)에서 `oldcozy/infra`의 `ci-cd/deploy.sh` 실행 |

## 넣기 전에
- 서버 노트북에 러너가 등록돼 있어야 한다: infra `ci-cd/RUNNER.md` 0~4번(사용자).
- 앱 쪽 코드는 바꾸지 않아도 된다. 배포는 지금처럼 `scripts/server/setup.sh`를 부른다.

## 앱 쪽 사실이 바뀌면 deploy.yml env를 같이 고친다
- 운영 폴더 `/mnt/d/prod/ruda`, 바깥 주소 `https://ruda.oldcozy.com`
- health: WSL 안 `8100/api/health`(본문에 `true`)·`3100/login`, Windows 쪽 `8100/api/health`
- 진행 중 작업 수: `BUSY_APP: ruda` → infra `laptop/watchdog/busy-count.sh`(watchdog과 같은 것, `jobs.status = 'running'`). 표가 바뀌면 그 파일만 고친다
- 연결기: 작업 스케줄러 `import-auto 연결기`, python 명령줄에 `scripts\agent.py serve`
- 연결기 코드로 보는 파일: `scripts/*.py`, `scripts/server/run_agent.cmd`

## 수동 실행
Actions → Deploy → Run workflow: `force`(새 커밋 없어도 다시 빌드·연결기 재시작), `no_wait`(진행 중 작업 안 기다림), `dry_run`(시험).
