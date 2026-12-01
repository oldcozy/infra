# 감시 서버(OCI) 올리기

OCI Always Free ARM 서버에 Prometheus·Blackbox·Grafana를 Docker로 올린다. 공개 포트는 22(SSH)만 쓰고, 그라파나는 Tailscale 안에서만 본다.
노트북 쪽(windows_exporter·안쪽 확인·watchdog)은 `laptop/README.md`. 둘은 순서가 상관없지만, 노트북 쪽이 끝나야 그라파나에 노트북 숫자가 찬다.

> 모든 단계는 **사용자가** 한다(가입·로그인·비밀번호 입력). 명령은 서버 SSH 창에 붙여 넣는다. `<...>`는 바꿔 넣을 곳.

## 0. 서버 만들기 (OCI 콘솔, 사용자)
1. OCI 가입(Always Free). 홈 지역은 일본으로 정함(2026-12-01, 나중에 못 바꿈). A1 자리가 없으면 1 OCPU/6GB로.
2. 컴퓨트 → 인스턴스 → 인스턴스 생성
   - 이미지: **Canonical Ubuntu 24.04** (aarch64)
   - 모양(Shape): **VM.Standard.A1.Flex**, OCPU **2**, 메모리 **12GB** — 옆에 **Always Free 적격** 표시가 있는지 본다
   - 부트 볼륨: 기본(약 47GB)이면 충분. 200GB 넘게 잡지 않는다(무료 한도)
   - 공인 IPv4: 할당(SSH 접속용). SSH 키: "키 쌍 생성" → 비공개 키 내려받아 보관(채팅·저장소에 올리지 않음)
3. 네트워크 보안 목록은 **기본 그대로**(22만 열림). 3000·9090 등은 **열지 않는다**.
4. 크레딧이 드는 것(유료 모양, 로드 밸런서, 추가 블록 볼륨 등)은 만들지 않는다.

> 참고: Always Free 인스턴스가 7일 동안 거의 놀면(CPU 사용이 아주 낮으면) Oracle이 회수할 수 있다. 회수되면 이 문서대로 다시 만든다(설정은 전부 이 저장소에 있다).

## 1. 접속
개발 PC cmd에서:
```
ssh -i <내려받은 키 파일> ubuntu@<서버 공인 IP>
```

## 2. 업데이트·Docker 설치
```
sudo apt-get update && sudo apt-get -y upgrade
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker ubuntu
exit
```
다시 `ssh ...`로 들어와서 확인:
```
docker version --format '{{.Server.Arch}} {{.Server.Version}}'     # arm64 ... 이 나오면 됨
docker compose version
```

## 3. Tailscale 설치·로그인
```
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up --hostname=oci-monitor
```
나온 주소를 브라우저에서 열고 **노트북과 같은 Tailscale 계정**으로 로그인한다. 그다음:
```
tailscale status                       # desktop-fmb81i0 이 보여야 함
tailscale ping desktop-fmb81i0         # pong 이 오면 됨
```
(Tailscale 관리 화면에서 이 서버의 "Key expiry"를 꺼 두면 몇 달 뒤 갑자기 끊기지 않는다.)

## 4. 설정 받기·비밀번호 넣기
```
git clone https://github.com/oldcozy/infra.git ~/infra
cd ~/infra/monitor
cp .env.example .env
chmod 600 .env
nano .env        # GRAFANA_ADMIN_PASSWORD= 뒤에 새 비밀번호. 저장: Ctrl+O, Enter, Ctrl+X
```
(저장소를 비공개로 돌린 뒤에는 `git clone`/`git pull`에 GitHub 로그인이 필요하다.)

## 5. 올리기
```
cd ~/infra/monitor
docker compose up -d
docker compose ps          # 세 개 모두 running(Up)
```

## 6. 그라파나를 Tailscale 안에만 열기
```
sudo tailscale serve --bg 3000
tailscale serve status     # https://oci-monitor.<내 tailnet>.ts.net 이 나옴
```
- 처음이면 "HTTPS 인증서를 켜라"는 안내가 나올 수 있다 → 나온 주소로 Tailscale 관리 화면에서 켠다(MagicDNS·HTTPS).
- 위 주소를 `.env`의 `GRAFANA_ROOT_URL=`에 넣고 `docker compose up -d` 한 번 더(안 넣어도 화면은 열린다).
- 이 설정은 재부팅해도 남는다. 끄기: `sudo tailscale serve --https=443 off`

## 7. 확인
서버에서:
```
# 대상 상태: laptop·outside_302·outside_200·blackbox·prometheus 가 모두 up 이어야 함
curl -s http://127.0.0.1:9090/api/v1/targets | grep -o '"job":"[a-z_0-9]*"\|"health":"[a-z]*"' | paste - - | sort | uniq -c

# 바깥 주소(1이면 정상)
curl -s 'http://127.0.0.1:9090/api/v1/query?query=probe_success' | grep -o '"instance":"[^"]*"\|"value":\[[^]]*\]' | paste - -

# 노트북(노트북 쪽 설치 뒤): windows_exporter 와 textfile
curl -s http://100.118.184.104:9182/metrics | grep -E '^windows_exporter_build_info|^laptop_inside_up|^laptop_watchdog_wsl_restarts_total'
```
Tailscale에 들어 있는 PC에서 브라우저로 `https://oci-monitor.<내 tailnet>.ts.net` → `admin` / 넣은 비밀번호 → 대시보드 **서버 노트북**.

## 바꾼 설정 반영
```
cd ~/infra && git pull
cd monitor && docker compose up -d                       # 이미지·compose 바뀜
curl -X POST http://127.0.0.1:9090/-/reload              # prometheus.yml만 바뀜
docker compose restart blackbox                          # blackbox.yml만 바뀜
```
대시보드 JSON은 1분 안에 저절로 다시 읽는다(화면에서 고친 것은 저장되지 않음 → JSON을 고쳐 커밋).

## 안 될 때
| 증상 | 볼 것 |
|---|---|
| `laptop` 대상이 down | 노트북 켜짐·절전, `tailscale ping desktop-fmb81i0`, 노트북 방화벽 규칙(`laptop/README.md` 2단계), 노트북에서 `sc query windows_exporter` |
| `laptop`은 up인데 `laptop_inside_*`가 없음 | 노트북 작업 "infra 안쪽 확인"이 도는지, `C:\ProgramData\infra-metrics\inside.prom`이 있는지 |
| `outside_*`가 0 | 그라파나 "바깥 상태코드": 0 = 연결 실패, 5xx(530/502) = 터널 뒤 문제 |
| 그라파나가 안 열림 | `docker compose ps`, `tailscale serve status`, 접속하는 PC가 Tailscale에 들어 있는지 |
| 디스크 | Prometheus는 30일 또는 8GB 중 먼저 닿는 쪽까지만 보관 |

## 쓰는 자원
Prometheus 메모리 한도 1GB, Grafana 512MB, Blackbox 128MB(서버 12GB 중). 데이터는 Docker 볼륨 `monitor_prometheus-data`, `monitor_grafana-data`.
알림(메일·메신저)은 아직 없다(채널은 나중에 정함).
