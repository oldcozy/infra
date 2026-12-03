#!/bin/sh
# OCI API 키를 WSL 홈(~/.oci)에 넣는다. WSL 보통 사용자로 돌린다.
#   sh laptop/oci-retry/setup-key.sh <설정 글 파일> <개인 키 .pem>
# 설정 글 파일: 콘솔 "Configuration file preview"를 메모장에 붙여 저장한 것.
# 키 내용은 화면에 찍지 않는다.
set -eu

if [ "$#" -ne 2 ]; then
  echo "쓰는 법: sh $0 <설정 글 파일> <개인 키 .pem>" >&2
  exit 2
fi
conf_src=$1
key_src=$2
[ -f "$conf_src" ] || { echo "설정 글 파일이 없다: $conf_src" >&2; exit 2; }
[ -f "$key_src" ] || { echo "개인 키 파일이 없다: $key_src" >&2; exit 2; }
grep -q "BEGIN.*PRIVATE KEY" "$key_src" || { echo "개인 키 파일이 아니다(공개 키를 고른 것 아닌지): $key_src" >&2; exit 2; }

dir="$HOME/.oci"
mkdir -p "$dir"
chmod 700 "$dir"

# 키: 줄 끝(CR) 정리
tr -d '\r' < "$key_src" > "$dir/oci_api_key.pem"
chmod 600 "$dir/oci_api_key.pem"

# 설정: 줄 끝(CR)·BOM 정리, key_file 줄은 우리 경로로 바꾼다
tr -d '\r' < "$conf_src" | sed '1s/^\xEF\xBB\xBF//' | grep -v '^[[:space:]]*key_file' > "$dir/config.tmp"
grep -q '^\[' "$dir/config.tmp" || { rm -f "$dir/config.tmp"; echo "설정 글에 [DEFAULT] 줄이 없다" >&2; exit 2; }
for k in user fingerprint tenancy region; do
  grep -q "^[[:space:]]*${k}[[:space:]]*=" "$dir/config.tmp" || { rm -f "$dir/config.tmp"; echo "설정 글에 $k 줄이 없다" >&2; exit 2; }
done
printf 'key_file=%s\n' "$dir/oci_api_key.pem" >> "$dir/config.tmp"
mv "$dir/config.tmp" "$dir/config"
chmod 600 "$dir/config"

echo "넣었다: $dir/config, $dir/oci_api_key.pem"
echo "지역: $(sed -n 's/^[[:space:]]*region[[:space:]]*=[[:space:]]*//p' "$dir/config")"
echo "이제 Windows 쪽 원본 두 파일(내려받기 폴더)은 지워도 된다."
