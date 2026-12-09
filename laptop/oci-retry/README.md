# OCI 무료 서버 자리 잡기 (서버 노트북에서 계속 재시도)

OCI 무료 ARM 서버(`infra-monitor`)는 도쿄에서 계속 "Out of capacity"다. 자리가 날 때까지 **서버 노트북 WSL**이 5분마다 만들기를 시도한다. 브라우저 로그인은 1시간쯤에 풀리지만 API 키는 안 풀린다.

- 만드는 것: `VM.Standard.A1.Flex` **2 OCPU / 12GB**(무료 한도 전부), Canonical Ubuntu 24.04, 부트 볼륨 기본 크기, 이미 있는 공용 서브넷, 공인 IP 자동, SSH 공개 키는 `infra-monitor.pub`.
- 무료 한도를 넘는 크기는 스크립트가 거절한다. 네트워크는 새로 만들지 않는다. 같은 이름 서버가 이미 있으면 아무것도 안 한다.
- 만들어지면 표시 파일(`created`)을 남기고 더 시도하지 않는다.

| 파일 | 하는 일 |
|---|---|
| `oci_retry.py` | 한 번 시도(자리 없으면 조용히 끝) |
| `setup-key.sh` | API 키와 설정을 WSL `~/.oci`에 넣기 |
| `install.sh` | 파이썬 `oci` 설치, systemd 타이머 걸기(`remove`로 지움) |
| `infra-monitor.pub` | 서버에 넣을 SSH 공개 키(개인 키는 회사 PC에만) |
| `test_oci_retry.py` | 가짜 OCI로 하는 시험 |

## 순서 (사용자, 서버 노트북)

> 명령은 **cmd**에 한 줄씩 붙여 넣는다. `<...>`는 바꿔 넣는다.

### 1. API 키 만들기 (노트북 브라우저, OCI 콘솔)
1. 오른쪽 위 프로필(사람 모양) → **User settings** → 위쪽 탭 **Tokens and keys** → **API keys** 칸의 **Add API key**. 바로 가는 주소: `https://cloud.oracle.com/identity/domains/my-profile/auth-tokens?region=ap-tokyo-1`
2. **Generate API key pair** → **Download private key**(`.pem` 파일이 내려받기 폴더에 생김) → **Add**.
3. 뜨는 **Configuration file preview** 글을 **Copy** → 메모장에 붙여 넣고 내려받기 폴더에 `oci-config.txt`로 저장. (`key_file=` 줄은 그대로 둬도 된다. 스크립트가 고친다.)

키 내용은 채팅·메일에 붙이지 않는다.

### 2. infra 받기
`main`에 push하면 자동으로 받아진다(`ci-cd/RUNNER.md` 11번, 러너 등록 뒤). 손으로 받을 때만:
```
cd /d D:\prod\infra && git pull
```
(폴더가 없으면 `git clone https://github.com/oldcozy/infra.git D:\prod\infra`)

### 3. 키를 WSL에 넣기
```
wsl -d Ubuntu --cd /mnt/d/prod/infra --exec sh laptop/oci-retry/setup-key.sh /mnt/c/Users/<윈도우 사용자>/Downloads/oci-config.txt /mnt/c/Users/<윈도우 사용자>/Downloads/<내려받은 키>.pem
```
"넣었다"와 "지역: ap-tokyo-1"이 나오면 된다. 그 뒤 내려받기 폴더의 두 파일은 지운다.

### 4. 타이머 걸기 (root)
```
wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/oci-retry/install.sh
```
끝에 "지금 한 번 시도" 결과가 나온다. `자리 없음: 2 OCPU / 12GB`면 정상으로 돌고 있는 것이다.

### 5. 확인
```
wsl -d Ubuntu --exec sh -c "tail -n 5 ~/.local/state/infra-oci/retry.log"
```
| 기록 | 뜻 |
|---|---|
| `자리 없음` | 정상. 계속 시도 중 |
| `만들어짐` + `주소: 공인 ...` | 잡힘. `monitor/SETUP.md`로 넘어간다 |
| `이미 있음` | 같은 이름 서버가 있어서 멈춤 |
| `잠시 쉼 ... 429` | 요청이 잦다고 함. 알아서 다음에 다시 |
| `문제: ...` | 사람이 봐야 함(키·설정·서브넷). 고칠 때까지 5분마다 같은 줄이 쌓인다 |

타이머 상태: `wsl -d Ubuntu --exec systemctl list-timers infra-oci-retry.timer`

잡혔는지 한 번에 보기(마지막 두 줄 + 잡힘·문제 줄만. 사용자가 이 명령 결과를 메인 세션에 붙여 알린다):
```
wsl -d Ubuntu --exec sh -c "tail -n 2 ~/.local/state/infra-oci/retry.log; grep -h '만들어짐\|주소:\|문제' ~/.local/state/infra-oci/retry.log | tail -n 3"
```

## 바꾸기·멈추기
- 멈추고 지우기: `wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/oci-retry/install.sh remove`
- 서버가 만들어진 뒤에는 타이머가 아무것도 안 한다. 지워도 되고 둬도 된다. 서버를 지우고 다시 잡으려면 `~/.local/state/infra-oci/created`를 지운다.
- 작은 크기도 받기(2/12가 안 되면 1 OCPU/6GB): `/etc/systemd/system/infra-oci-retry.service.d/sizes.conf`에 `[Service]`와 `Environment=OCI_SIZES=2:12,1:6` 두 줄을 넣고 `systemctl daemon-reload`. 기본은 2/12만. **2026-12-03 노트북에 이렇게 켜 둠.** 만들기 요청을 연달아 보내면 OCI가 429로 거절해서(12-03에 봄) 크기 사이에 쉰다. 쉬는 시간은 스스로 가장 짧은 값을 찾는다: 60초에서 시작해 둘째 요청이 429 없이 답을 받으면 다음 회차에 10초 줄이고, 429가 나면 그 간격을 "안 되는 값"으로 적고 20초 늘린 뒤, 안 되는 값 바로 위(+10초)에서 멈춘다(기록 `~/.local/state/infra-oci/gap.json`, 로그에 "간격 N초"). `OCI_GAP_SEC`를 주면 그 값으로 고정.
- 간격: `OCI_RETRY_INTERVAL=10min`을 앞에 주고 `install.sh`를 다시 돌린다. 5분보다 짧게 하지 않는다(429).
- 만든 API 키를 없애려면 콘솔 같은 화면에서 지우고, WSL에서 `rm -r ~/.oci`.

## 알아 둘 것
- 작은 서버(E2.1.Micro)를 먼저 쓰는 동안(2026-12-08 결정)에도 이 타이머는 **그대로** 둔다. Micro는 사용자가 콘솔에서 `infra-monitor-micro`라는 이름으로 만든다(`monitor/SETUP.md` M0). 이름이 `infra-monitor`면 이 스크립트가 "이미 있음"으로 멈추니 겹치지 않게 한다. A1 한도 계산은 A1 모양만 세므로 Micro가 있어도 바뀌지 않는다.
- `wsl --shutdown`(watchdog)이나 재부팅 뒤에도 타이머는 WSL이 켜지면 2분 뒤부터 다시 돈다.
- 무료 한도 근거: Oracle 문서 "Always Free Resources"(2026-12-02 확인) — A1은 월 1,500 OCPU시간·9,000GB시간 = 2 OCPU/12GB, 홈 지역에서만.
- 시험(가짜 OCI): `<venv>/bin/python laptop/oci-retry/test_oci_retry.py` → 14개 통과(2026-12-03. CI에서도 돈다).
- 실제 노트북: 2026-12-02 14:22 사용자가 3·4단계를 돌려 타이머가 걸렸고 첫 시도 기록이 `자리 없음: 2 OCPU / 12GB (AP-TOKYO-1-AD-1)`로 나왔다(WSL 파이썬 3.14, oci 2.193.0). 만들어지는 경우는 아직 못 봤다.

## 감시 지표 (12-10)
회차가 끝날 때마다 결과를 `/mnt/c/ProgramData/infra-metrics/oci-retry.prom`(textfile, 임시 파일 → rename)에 남긴다. 로그(`retry.log`) 동작은 그대로다.
- `laptop_oci_retry_last_result{result}`: 마지막 회차 결과 한 줄만 1. 값은 `no_capacity`(자리 없음)·`rate_limited`(429 쉼)·`problem`(사람이 봐야 함)·`created`·`exists`·`retry_later`(네트워크 끊김).
- `laptop_oci_retry_last_run_timestamp_seconds`: 마지막 회차 끝난 시각. `laptop_oci_retry_runs_total{result}`: 결과별 횟수(`~/.local/state/infra-oci/counts.json`에 이어 셈).
- 그 폴더가 없거나 쓰기가 안 되면 조용히 건너뛴다(재시도 본래 일에 영향 없음). 폴더 위치는 `OCI_METRICS_DIR`로 바꾼다.
- 타이머는 WSL 보통 사용자로 돈다. 그 사용자가 `/mnt/c/ProgramData/infra-metrics`에 쓸 수 있는지는 실제 노트북에서 확인해야 한다(안 되면 `oci-retry.prom`이 안 생김): `wsl -d Ubuntu --exec sh -c "touch /mnt/c/ProgramData/infra-metrics/t && rm /mnt/c/ProgramData/infra-metrics/t && echo 쓰기 가능"`.
