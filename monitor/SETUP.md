# 감시 서버(OCI) 올리기

OCI Always Free ARM 서버에 Prometheus·Blackbox·Grafana를 Docker로 올린다. 공개 포트는 22(SSH)만 쓰고, 그라파나는 Tailscale 안에서만 본다.
노트북 쪽(windows_exporter·안쪽 확인·watchdog)은 `laptop/README.md`. 둘은 순서가 상관없지만, 노트북 쪽이 끝나야 그라파나에 노트북 숫자가 찬다.

> 모든 단계는 **사용자가** 한다(가입·로그인·비밀번호 입력). 명령은 서버 SSH 창에 붙여 넣는다. `<...>`는 바꿔 넣을 곳.

> **지금(2026-12-08)은 ARM 자리가 없어서 작은 무료 서버(E2.1.Micro, 1GB)에 먼저 올린다** → 바로 아래 "작은 서버(Micro)로 먼저 올리기". ARM은 노트북 타이머(`laptop/oci-retry`)가 계속 잡고 있고, 잡히면 0~7절(ARM)대로 올린 뒤 "ARM으로 옮기기"를 한다.

## 작은 서버(Micro)로 먼저 올리기

| | ARM (본래 계획) | Micro (지금) |
|---|---|---|
| 모양 | VM.Standard.A1.Flex 2 OCPU / 12GB, arm64 | **VM.Standard.E2.1.Micro** 1/8 OCPU / 1GB, x86(amd64) |
| 이름 | `infra-monitor` | **`infra-monitor-micro`** |
| Tailscale 이름 | `oci-monitor` | **`oci-monitor-micro`** |
| compose | `docker-compose.yml`만 | `docker-compose.yml` + **`docker-compose.micro.yml`**(`.env`의 `COMPOSE_FILE` 한 줄) |
| Prometheus 보관 | 30일 또는 8GB | 15일 또는 4GB |

설정 파일(`prometheus.yml`·`blackbox.yml`·대시보드)은 두 서버가 **같다**. 다른 것은 메모리 한도·보관 기간뿐이라 덮어쓰기 파일 하나(`docker-compose.micro.yml`)에만 둔다. 그래서 옮길 때 `.env`에서 한 줄만 지우면 된다. 이미지 세 개는 amd64·arm64 둘 다 있다(2026-12-08 확인).

### M0. 서버 만들기 (회사 PC 브라우저, OCI 콘솔)
노트북 타이머(ARM 재시도)는 **그대로 둔다**. Micro는 무료 한도가 따로라(Micro 2대까지) ARM 자리를 빼앗지 않는다.
1. 컴퓨트 → 인스턴스 → **인스턴스 생성**
   - 이름: **`infra-monitor-micro`** — `infra-monitor`로 하면 노트북 타이머가 "이미 있음"으로 보고 ARM 시도를 멈춘다.
   - 이미지: **Canonical Ubuntu 24.04** (x86용. 이름에 `aarch64`가 **없는** 것)
   - 모양(Shape): **VM.Standard.E2.1.Micro** — 옆에 **Always Free 적격** 표시가 있는지 본다. 다른 모양은 고르지 않는다.
   - 네트워킹: **기존 VCN**과 **기존 공용 서브넷**을 고른다(ARM 타이머가 쓰는 것과 같은 것). "새 VCN 만들기"가 기본으로 골라져 있을 수 있으니 확인. 공인 IPv4: 할당.
   - SSH 키: **공개 키 붙여 넣기** → 저장소의 `laptop/oci-retry/infra-monitor.pub` 내용을 붙여 넣는다(개인 키는 회사 PC에만 있는 그 키). "키 쌍 생성"은 쓰지 않는다.
   - 부트 볼륨: **기본 크기 그대로**("사용자 정의 부트 볼륨 크기" 켜지 않음). 무료 블록 볼륨은 모두 합쳐 200GB(ARM 부트 약 47GB + Micro 부트 약 47GB면 충분히 안).
2. 누르기 전 요약 화면에서 모양 "VM.Standard.E2.1.Micro", 이미지 "Canonical Ubuntu 24.04"인지 한 번 더 본다(화면이 저절로 새로 고쳐져 값이 바뀔 수 있음).
3. 만들어지면 공인 IP를 적어 둔다. 보안 목록은 기본 그대로(22만). 3000·9090은 열지 않는다.
4. "Out of capacity"가 나오면 몇 시간 뒤 다시 누른다. 며칠 계속되면 메인 세션에 알린다(그때 `laptop/oci-retry`에 Micro 만들기를 넣는 안을 다시 본다).

### M1. 접속 (회사 PC cmd)
```
ssh -i "<infra-monitor 개인 키 파일>" ubuntu@<Micro 공인 IP>
```
여기부터 M6까지는 이 SSH 창(서버)에 붙여 넣는다.

### M2. 스왑 2GB 만들기 (서버)
1GB로는 그라파나가 켜질 때나 `apt upgrade` 때 모자랄 수 있다. 디스크에 2GB짜리 예비 메모리를 만든다(무료 부트 볼륨 안에서).
```
sudo fallocate -l 2G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
echo 'vm.swappiness=10' | sudo tee /etc/sysctl.d/99-swap.conf
sudo sysctl -p /etc/sysctl.d/99-swap.conf
free -m
```
`free -m`의 `Swap:` 줄 total이 2047쯤이면 된다. (`vm.swappiness=10`: 정말 모자랄 때만 스왑을 쓰게 한다.)

### M3. 업데이트·Docker (서버)
위 **2절**과 같다. 확인에서 `amd64 ...`가 나오면 된다(ARM은 arm64).

### M4. Tailscale (서버. 로그인은 사용자)
위 **3절**과 같고, 이름만 다르게:
```
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up --hostname=oci-monitor-micro
```
나온 주소를 브라우저에서 열고 노트북과 같은 계정으로 로그인. `tailscale ping desktop-fmb81i0`에 pong이 오면 된다. 관리 화면에서 이 서버의 "Key expiry"를 끈다.

### M5. 설정 넣기 (회사 PC cmd → 서버)
infra 저장소는 비공개라 서버에서 `git clone`하려면 GitHub 로그인이 필요하다. Micro는 잠깐 쓰는 서버라 **회사 PC에서 `monitor` 폴더만 복사**한다(서버에 GitHub 토큰을 두지 않음). 회사 PC cmd에서(서버 SSH 창 말고 새 cmd 창):
```
cd /d D:\dev\infra && git pull
ssh -i "<infra-monitor 개인 키 파일>" ubuntu@<Micro 공인 IP> "mkdir -p ~/infra"
scp -i "<infra-monitor 개인 키 파일>" -r "D:\dev\infra\monitor" ubuntu@<Micro 공인 IP>:infra/
```
(회사 PC의 `D:\dev\infra\monitor`에 `.env`가 있으면 복사 전에 지우거나 옮긴다. 비밀번호는 서버에서 새로 넣는다.)

다시 서버 SSH 창에서:
```
cd ~/infra/monitor
cp .env.example .env
chmod 600 .env
nano .env
```
`nano`에서 두 군데를 고친다: `GRAFANA_ADMIN_PASSWORD=` 뒤에 새 비밀번호, 그리고 `# COMPOSE_FILE=docker-compose.yml:docker-compose.micro.yml` 줄 맨 앞의 `# `를 지운다. 저장: Ctrl+O, Enter, Ctrl+X. 확인:
```
docker compose config | grep -E 'mem_limit|retention'
```
`mem_limit: "314572800"`(300MB)·`"67108864"`(64MB)·`"335544320"`(320MB), `retention.time=15d`가 보이면 Micro 설정이 읽힌 것이다.

나중에 설정이 바뀌면: 회사 PC에서 `git pull` 뒤 위 `scp` 줄만 다시(서버의 `.env`는 덮이지 않는다. 회사 PC 쪽에 `.env`가 없으니까). 그다음 서버에서 아래 "바꾼 설정 반영"의 `docker compose up -d` 줄부터.

### M6. 올리기·그라파나 열기 (서버 + Cloudflare)
그라파나는 `monitor.oldcozy.com`(Cloudflare 터널 `monitor-oci` + Access "허용 2명", 세션 1개월)으로 본다(2026-12-08 결정). `tailscale serve`는 쓰지 않는다.
1. (Cloudflare, 처음 한 번) 터널 `monitor-oci` 만들기 → 토큰을 서버 `.env`의 `CLOUDFLARE_TUNNEL_TOKEN=`에 사용자가 넣는다(`COMPOSE_PROFILES=tunnel`, `GRAFANA_ROOT_URL=https://monitor.oldcozy.com/`도). 토큰 넣기 한 줄:
```
cd ~/infra/monitor && read -rsp '터널 토큰: ' t && echo && t=${t##* } && grep -v '^CLOUDFLARE_TUNNEL_TOKEN=' .env > .env.t && printf 'CLOUDFLARE_TUNNEL_TOKEN=%s
' "$t" >> .env.t && mv .env.t .env && chmod 600 .env && unset t && grep -c '^CLOUDFLARE_TUNNEL_TOKEN=eyJ' .env
```
2. 서버에서:
```
cd ~/infra/monitor
docker compose up -d
docker compose ps          # blackbox·prometheus·grafana·cloudflared
docker compose logs cloudflared | grep Registered
```
3. (Cloudflare) **Access 앱을 먼저**: `monitor` → `monitor.oldcozy.com`, 정책 "허용 2명", 세션 1 month. **그다음** 터널 경로: `monitor.oldcozy.com` → `http://grafana:3000`(DNS는 저절로). 순서를 바꾸면 잠깐 그라파나 로그인 화면이 Access 없이 열린다.
4. 확인: `curl -s -o /dev/null -w "%{http_code}" https://monitor.oldcozy.com/` → `302`(Access 로그인으로). 그라파나는 1/8 OCPU라 처음 켜질 때 몇 분 걸릴 수 있다.

### M7. 노트북 연결 (노트북 관리자 cmd, 아직 안 했으면)
Prometheus는 노트북 `100.118.184.104:9182`를 가져온다. 노트북 쪽은 `laptop/README.md` **2절**(windows_exporter 설치·방화벽)을 한 번 하면 된다. 방화벽은 Tailscale 대역 전체(100.64.0.0/10)를 허용하므로 Micro·ARM 어느 쪽이든 따로 고칠 것이 없다.

### M8. 확인·메모리 보기 (서버)
대상 확인은 아래 **7절**과 같다. 메모리:
```
free -m
docker stats --no-stream
```
`docker stats`의 MEM USAGE를 메인 세션에 알려 주면 아래 어림을 실제 숫자로 바꾼다. `free -m`의 `available`이 100MB 밑으로 자주 내려가거나 스왑 `used`가 계속 늘면 알린다.

### Micro 메모리 어림
**어림이다**(1GB 서버에서 재 본 적 없음. 각 프로그램의 흔한 쓰임새와 이 저장소의 수집 양으로 짐작). 수집 양: 노트북 windows_exporter(cpu·disk·memory·net·os·service·system·textfile) 수천 줄 + 바깥 주소 4개 + 자기 자신 → Prometheus 시계열 약 5천~8천 개.

| 무엇 | 평소 (MB, 어림) | 한도 (MB) |
|---|---|---|
| Ubuntu 24.04 바탕(systemd·journald·sshd·snapd·Oracle Cloud Agent) | 200~250 | – |
| Docker(dockerd·containerd) | 60~90 | – |
| Tailscale(tailscaled) | 30~50 | – |
| Prometheus | 100~180 | 300 |
| Grafana | 120~200 (켜질 때 더) | 320 |
| Blackbox | 10~20 | 64 |
| Alertmanager(12-12 추가) | 15~30 | 48 |
| **합계** | **약 520~790** | 컨테이너 한도 합 684 |

Micro가 실제로 쓸 수 있는 메모리는 1GB보다 조금 적다(커널 몫 빼고 약 950MB). 평소엔 들어가고, 그라파나 시작·Prometheus 압축(2시간마다)·`apt upgrade`처럼 잠깐 느는 때는 스왑 2GB가 받는다. 컨테이너 한도는 "평소보다 넉넉하게, 셋 합쳐도 서버 전체를 못 넘게" 잡았다. 한 컨테이너가 한도에 닿으면 그 컨테이너만 다시 켜진다(`restart: unless-stopped`).

CPU도 작다(1/8 OCPU, 잠깐은 더 씀). 대시보드를 긴 기간(30일 등)으로 열면 느릴 수 있다 — 기본 화면(몇 시간)으로 본다.

### 알림 메일(Alertmanager + Gmail) 켜기 — 12-12 추가
Alertmanager가 Prometheus의 알림 규칙(`monitor/alert-rules.yml`)을 받아 Gmail로 메일을 보낸다. 그라파나 알림은 쓰지 않는다. 메일 주소·앱 비밀번호는 서버 `monitor/.env`에만 둔다(저장소에 없음). 시작할 때 `alertmanager/alertmanager.yml.tmpl`의 자리표시를 `.env` 값으로 바꿔 컨테이너 안 `/tmp/alertmanager.yml`을 만들고, 비밀번호는 `/tmp/smtp_pass`에 쓴다(환경 변수를 설정 파일이 직접 못 펼치기 때문).

**① 사용자가 할 일 (먼저)**
1. 보내는 Gmail 계정에서 Google 계정 → 보안 → 2단계 인증을 켠다 → 같은 곳 "앱 비밀번호"에서 하나 만든다(16자리).
2. 감시 서버 SSH 창에서 `~/infra/monitor/.env`를 열어 아래 세 줄(필요하면 넷째)을 채운다. 값은 채팅·커밋에 적지 않는다.
   ```
   ALERT_SMTP_USER=<보내는 Gmail 주소>
   ALERT_SMTP_PASSWORD=<앱 비밀번호, 띄어쓰기 없이>
   ALERT_TO=<받을 주소>
   # ALERT_FROM=<보낸 사람 표시, 비우면 ALERT_SMTP_USER>
   ```
   `chmod 600 ~/infra/monitor/.env`

**② 파일 올리기 (회사 PC cmd, 저장소 폴더에서)**
```
scp -i ~/.ssh/oci-infra.key monitor/docker-compose.yml monitor/docker-compose.micro.yml monitor/prometheus.yml monitor/alert-rules.yml ubuntu@161.33.153.205:infra/monitor/
ssh -i ~/.ssh/oci-infra.key ubuntu@161.33.153.205 "mkdir -p infra/monitor/alertmanager"
scp -i ~/.ssh/oci-infra.key monitor/alertmanager/alertmanager.yml.tmpl monitor/alertmanager/kr.tmpl ubuntu@161.33.153.205:infra/monitor/alertmanager/
```

**③ 올리기 (서버)**
```
cd ~/infra/monitor
docker compose config -q && echo 설정OK     # .env의 ALERT_* 가 비어도 통과한다(아래 참고)
docker compose up -d
docker compose ps                            # alertmanager Up, prometheus Up
docker compose logs --tail 20 alertmanager   # "Listening on :9093" 이 보이면 정상
curl -s http://127.0.0.1:9090/api/v1/rules | head -c 300   # 규칙이 읽혔는지
curl -s http://127.0.0.1:9090/api/v1/alertmanagers          # activeAlertmanagers 에 alertmanager:9093
```
Prometheus 설정만 다시 읽힐 때는 `curl -X POST http://127.0.0.1:9090/-/reload`.

`.env`의 `ALERT_SMTP_USER`·`ALERT_SMTP_PASSWORD`·`ALERT_TO`가 비어 있어도 compose 명령(ps·logs·다른 서비스 up)은 멈추지 않는다. 이때 alertmanager는 "알림 메일 설정이 비어 있습니다" 안내 한 줄을 로그에 남기고 대기만 하고(재시작 반복 없음), Prometheus는 알림 보내기 실패만 로그에 남기고 나머지는 정상이다. `.env`를 채운 뒤 `docker compose up -d alertmanager`로 다시 띄우면 된다.

**④ 시험 메일 (서버)** — 가짜 알림 하나를 보낸다. 1~2분 안에 받은편지함(스팸함도)에 `[알림] 시험알림` 메일이 와야 한다.
```
curl -s -XPOST http://127.0.0.1:9093/api/v2/alerts -H 'Content-Type: application/json' -d '[{"labels":{"alertname":"시험알림","severity":"info"},"annotations":{"summary":"시험 메일입니다","description":"Alertmanager→Gmail 연결 확인용. 무시해도 됩니다."}}]'
```
(group_wait 30초 뒤에 보낸다. "풀림" 메일은 알림이 끝나는 5분 뒤쯤 온다.) 안 오면 `docker compose logs alertmanager`에서 `smtp`·`535`(비밀번호 틀림)·`i/o timeout`(587 막힘)을 찾는다. 설정 검사: `docker compose exec alertmanager amtool check-config /tmp/alertmanager.yml`.

**⑤ 알림 규칙 요약** (한국어 이름, 되풀이 4시간, 풀리면 "풀림" 메일)
| 이름 | 조건 | 기다림 |
|---|---|---|
| 노트북수집끊김 | `up{job="laptop"}==0` | 5분 |
| 바깥주소실패 | `probe_success{job=~"outside_.*"}==0`(주소별) | 5분 |
| 블랙박스꺼짐 | `up{job="blackbox"}==0` | 5분 |
| WSL다시켜짐 | watchdog WSL 재시작·켜기 횟수가 15분 안에 늘어남 | 바로 |
| 컨테이너다시띄움 | `laptop_watchdog_container_restarts_total` 15분 안 증가(앱별) | 바로 |
| 앱안쪽응답없음 | `laptop_watchdog_fail_streak>=5`, 배포·멈춤 표시 없을 때 | 5분 |
| 앱연결기안붙음·죽음 | `laptop_agent_connected==0` / PID 죽음, 배포·멈춤 표시 없을 때 | 5분 |
| WSL켜기실패반복 | `laptop_watchdog_wsl_up_fail_streak>=2` | 5분 |
| 이미지없음 | `laptop_watchdog_image_missing==1` | 15분 |
| watchdog멈춤표시잊음 | `laptop_watchdog_paused==1` | 3시간 |
| 디스크여유부족·못잼 | `laptop_disk_low==1` / `laptop_disk_measured==0` | 5분 / 15분 |
| 배포실패 | `infra_deploy_last_success==0`(앱별) | 5분 |

이슈 #8이 만드는 `laptop_outbound_ok`(WSL 바깥 연결) 규칙은 지표가 아직 없어 `alert-rules.yml`에 주석으로만 있다. 지표가 생기면 주석을 풀고 이름을 맞춘다.

**메모리(어림, 재 본 적 없음)**: Alertmanager는 한도 48MB(Micro)·128MB(ARM), 평소 15~30MB. 위 Micro 합계(520~790MB)에 더해 약 535~820MB, 컨테이너 한도 합은 684→732MB. 스왑 2GB가 받쳐 주지만, `docker stats`에서 alertmanager가 한도에 자주 닿거나 `free -m`의 available이 100MB 밑이면 메인 세션에 알린다.

### ARM으로 옮기기 (ARM이 잡히면)
노트북 타이머 기록에 "만들어짐"이 나오면:
1. ARM을 위 **0~7절** 그대로 올린다(이름 `oci-monitor`, `.env`에 `COMPOSE_FILE` 줄은 **넣지 않음**). Micro는 아직 끄지 않는다. 둘이 같이 노트북을 가져와도 괜찮다(노트북 부담 아주 작음).
2. 데이터: **버리는 것을 권한다.** 대시보드·설정은 저장소에 있어 ARM에서 그대로 생기고, 잃는 것은 Micro가 모은 15일 안쪽 기록뿐이다. 기록을 꼭 남기려면 아래 "기록 옮기기".
3. ARM 그라파나(`https://oci-monitor.<내 tailnet>.ts.net`)에서 노트북·바깥 주소가 초록인 것을 본 뒤 Micro를 정리한다:
   - Micro 서버 SSH 창: `cd ~/infra/monitor && docker compose down` 다음 `sudo tailscale logout`
   - 회사 PC 브라우저, OCI 콘솔: 인스턴스 `infra-monitor-micro` → **종료(Terminate)** → "부트 볼륨 영구 삭제"를 **켜고** 종료(부트 볼륨이 남으면 무료 블록 볼륨 200GB를 계속 차지한다).
   - Tailscale 관리 화면에서 `oci-monitor-micro`가 남아 있으면 지운다.

**기록 옮기기(골랐을 때만).** Prometheus 기록 형식은 x86·ARM 같다. 그라파나 데이터는 옮기지 않는다(대시보드는 저장소에서 다시 생김).
- Micro 서버 SSH 창:
  ```
  cd ~/infra/monitor && docker compose stop prometheus
  docker run --rm -v monitor_prometheus-data:/d:ro -v "$HOME":/out alpine:3.22 tar czf /out/prom.tgz -C /d .
  ```
- 회사 PC cmd(받아서 ARM으로 넘김):
  ```
  scp -i "<infra-monitor 개인 키 파일>" ubuntu@<Micro 공인 IP>:prom.tgz "%TEMP%\prom.tgz"
  scp -i "<infra-monitor 개인 키 파일>" "%TEMP%\prom.tgz" ubuntu@<ARM 공인 IP>:prom.tgz
  del "%TEMP%\prom.tgz"
  ```
- ARM 서버 SSH 창(5절로 한 번 올린 뒤):
  ```
  cd ~/infra/monitor && docker compose stop prometheus
  docker run --rm -v monitor_prometheus-data:/d -v "$HOME":/in alpine:3.22 sh -c 'rm -rf /d/* && tar xzf /in/prom.tgz -C /d'
  docker compose start prometheus && rm ~/prom.tgz
  ```
  옮기는 동안(몇 분) 생긴 빈 칸은 그래프에 끊김으로 보인다.

## 0. 서버 만들기 (ARM. OCI 콘솔, 사용자)
> 지금은 노트북 타이머(`laptop/oci-retry`)가 대신 시도하고 있다. 아래는 콘솔에서 손으로 만들 때.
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
브라우저로 `https://monitor.oldcozy.com` → Cloudflare 메일 인증 → `admin` / 넣은 비밀번호 → 대시보드 **서버**.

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
| 디스크 | Prometheus는 30일 또는 8GB(Micro는 15일 또는 4GB) 중 먼저 닿는 쪽까지만 보관 |
| Micro에서 컨테이너가 자꾸 다시 켜짐 | `docker compose ps`의 재시작, `docker stats --no-stream`, `free -m`. 한도에 닿는 것이면 숫자를 메인 세션에 알린다(`docker-compose.micro.yml` 한도 조정) |

## 쓰는 자원
ARM: Prometheus 메모리 한도 1GB, Grafana 512MB, Blackbox 128MB(서버 12GB 중). Micro: 300MB·320MB·64MB(+Alertmanager 48MB)(위 "Micro 메모리 어림"). 데이터는 Docker 볼륨 `monitor_prometheus-data`, `monitor_grafana-data`.
알림은 Alertmanager + Gmail(위 "알림 메일 켜기"). Alertmanager 한도 Micro 48MB·ARM 128MB.
