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

## 2026-12-02 장애 뒤 공통 스크립트에 더해진 것 (이 틀 파일은 그대로, 다시 넣을 필요 없음)
- 받기·빌드 전에 디스크 여유를 본다. 기본 기준: `/` 10GB, `/var/lib/docker` 10GB, `/mnt/c` 10GB, `/mnt/d` 20GB. 모자라면 아무것도 바꾸지 않고 실패한다. 바꾸려면 `deploy.yml` env에 `DISK_MIN_FREE_GB: "/:10 /mnt/c:10 /mnt/d:20"`처럼 적는다.
- 끝까지 성공한 배포의 커밋을 운영 저장소 `refs/infra-deploy/last-ok`에 적고, 바뀐 파일을 그 커밋부터 센다. 빌드·health·연결기 재시작이 실패한 배포는 다음 실행에서(새 커밋이 없어도) 못 끝낸 것을 다시 한다. 기록이 아직 없으면 예전처럼 서버 HEAD부터 센다(첫 기록은 빌드까지 성공한 배포에서 생긴다).

## 수동 실행
Actions → Deploy → Run workflow: `force`(새 커밋 없어도 다시 빌드·연결기 재시작), `no_wait`(진행 중 작업 안 기다림), `dry_run`(시험).

## 실행 목록 이름 (2026-12-10)
`ci.yml`·`deploy.yml`에 `run-name`이 생겨 Actions 목록에서 "CI · PR #번호 · 제목", push는 커밋 제목, 배포는 "배포 · <커밋 제목>"처럼 보인다(자세한 것은 infra `ci-cd/RUNNER.md` 14번).
앱 저장소는 앱 메인이 이 틀의 두 파일을 다시 가져가 넣어야 반영된다. `name: CI`·`name: Deploy`는 바꾸지 않는다.
