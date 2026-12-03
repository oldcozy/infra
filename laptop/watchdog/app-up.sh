#!/bin/sh
# watchdog이 앱 컨테이너를 다시 띄울 때 부른다(WSL, root). **빌드는 절대 하지 않는다.**
#   쓰는 법: sh app-up.sh <앱 운영 폴더> <다시 시작할 서비스 이름>
# 까닭(12-03): 예전에는 `docker compose up -d`를 그대로 불러서, 이미지가 없으면 watchdog이 이미지를 빌드했다.
#   빌드는 무겁고(12-02 장애가 빌드 중 디스크 가득), 배포의 디스크 확인·노트북 잠금을 거치지 않는다. 빌드는 배포(deploy.sh)만 한다.
# 끝 코드(watchdog.cmd가 이 숫자로 로그를 가른다):
#   0 다시 띄움
#   3 이미지 없음(빌드하지 않고 그만둠. 배포가 처음 빌드한다). 표준 출력에 없는 이미지 이름
#   4 폴더 없음·쓰는 법 틀림
#   5 `up -d --no-build` 실패      6 `restart` 실패
#   7 docker가 응답하지 않음(이미지가 있는지 알 수 없음)
set -u
dir=${1-}
svc=${2-}
[ -n "$dir" ] && [ -n "$svc" ] || exit 4
cd "$dir" 2>/dev/null || exit 4
timeout 20 docker version >/dev/null 2>&1 || exit 7

# 이 compose가 쓰는 이미지가 모두 있는지 본다. 목록을 못 읽으면(옛 compose) 건너뛰고 --no-build에 맡긴다
imgs=$(timeout 30 docker compose config --images 2>/dev/null) || imgs=
for i in $imgs; do
  if ! timeout 20 docker image inspect "$i" >/dev/null 2>&1; then
    echo "$i"
    exit 3
  fi
done

rc=0
timeout 180 docker compose up -d --no-build >/dev/null 2>&1 || rc=5
timeout 180 docker compose restart "$svc" >/dev/null 2>&1 || { [ "$rc" -ne 0 ] || rc=6; }
exit "$rc"
