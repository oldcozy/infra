#!/bin/sh
# 저장소 기본 검사(도구 설치 없이 되는 것만): CI가 돌리고, 손으로도 돌릴 수 있다.
#   (리눅스·WSL, 또는 Windows 작업 폴더면 Git Bash) sh ci-cd/tests/repo_check.sh
# 1) 모든 .sh 문법(sh -n)  2) 모든 .json이 읽히는지  3) 줄바꿈(.gitattributes 기준: .cmd·.bat·.ps1은 CRLF, 나머지 LF)
# 그 밖에 shellcheck·actionlint는 여기서 하지 않는다(.github/workflows/ci.yml의 lint 작업).
set -u
cd "$(dirname "$0")/../.." || exit 2
# 파일 목록을 못 읽으면 "0개 확인, 문제 없음"이 되지 않게 먼저 멈춘다
# (Windows git으로 만든 작업 폴더(worktree)는 WSL git이 못 읽는다 → 그때는 Git Bash에서 돌린다)
if ! git ls-files >/dev/null 2>&1 || [ -z "$(git ls-files '*.sh')" ]; then
  echo "git으로 파일 목록을 못 읽었어요: $(pwd) (Windows 작업 폴더면 Git Bash에서 돌려 주세요)" >&2
  exit 2
fi
# 아직 커밋 안 한 새 파일도 본다(.gitignore에 걸린 것은 빼고)
files() { git ls-files --cached --others --exclude-standard "$1"; }
# Windows의 python3는 가게로 보내는 빈 껍데기일 수 있다
PY=python3; python3 -c '' >/dev/null 2>&1 || PY=python
FAILN=0
bad() { FAILN=$((FAILN + 1)); echo "  ✗ $*"; }

echo "1. 셸 스크립트 문법(sh -n)"
n=0
for f in $(files '*.sh'); do
  n=$((n + 1))
  sh -n "$f" || bad "$f"
done
echo "  ${n}개 확인"

echo "2. JSON"
n=0
for f in $(files '*.json'); do
  n=$((n + 1))
  "$PY" -c 'import json, sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$f" || bad "$f"
done
echo "  ${n}개 확인"

echo "3. 줄바꿈"
# git ls-files --eol: "i/<저장소 안>  w/<작업 폴더>  attr/<규칙> <탭>경로"
# 저장소 안은 늘 LF여야 하고(i/crlf·i/mixed면 규칙 없이 커밋된 것), 작업 폴더는 규칙대로 풀려야 한다.
out=$(git ls-files --eol | awk -F '\t' '
  {
    split($1, a, " "); i = a[1]; w = a[2]; p = $2
    want = (p ~ /\.(cmd|bat|ps1)$/) ? "w/crlf" : "w/lf"
    if (i == "i/crlf" || i == "i/mixed") print p ": 저장소 안 줄바꿈이 " i " (LF여야 함. git add --renormalize)"
    else if (i == "i/lf" && w != "" && w != want && w != "w/none") print p ": 작업 폴더 줄바꿈이 " w " (" want " 여야 함. .gitattributes 확인)"
    n++
  }
  END { print "COUNT " n }')
printf '%s\n' "$out" | grep -v '^COUNT ' | while IFS= read -r line; do [ -z "$line" ] || echo "  ✗ $line"; done
FAILN=$((FAILN + $(printf '%s\n' "$out" | grep -vc '^COUNT ' || true)))
echo "  $(printf '%s\n' "$out" | sed -n 's/^COUNT //p')개 확인"

echo
if [ "$FAILN" -eq 0 ]; then echo "결과: 문제 없음"; else echo "결과: 문제 ${FAILN}개"; fi
[ "$FAILN" -eq 0 ]
