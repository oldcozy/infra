# WSL 안쪽 지표 (wsl-metrics)

12-10 장애(WSL 안 DNS 실패 + Windows 남은 메모리 0.44GB) 때 WSL 안쪽 숫자가 없어 원인을 가리지 못해서 만들었다.
`C:\ProgramData\infra-metrics\wsl.prom`(textfile)을 1분마다 쓴다. windows_exporter가 읽고 감시 서버가 가져간다.

| 지표 | 뜻 |
|---|---|
| `laptop_wsl_mem_total_bytes` · `_mem_available_bytes` · `_swap_used_bytes` | WSL 안 `/proc/meminfo` 메모리 전체·남은 것·스왑 사용 |
| `laptop_container_mem_bytes{app,container}` · `laptop_container_mem_limit_bytes` | `docker stats --no-stream` 컨테이너별 사용량·한도. `app`은 컨테이너 compose 운영 폴더 이름(`config.cmd`의 `RUDA_DIR`·`SSEOBOM_DIR`·`MYGPT_DIR`와 같게)으로 ruda·sseobom·mygpt, 모르면 other |
| `laptop_wsl_dns_ok{host}` · `laptop_wsl_dns_duration_seconds{host}` | WSL 안에서 `github.com` 이름 찾기 성공(1/0)·걸린 시간(3초 제한) |
| `laptop_wsl_metrics_timestamp_seconds` | 마지막으로 쓴 시각. 오래되면 WSL 쪽이 보고를 못 하는 것(굳음·꺼짐) |

Windows 쪽 VmmemWSL 메모리(`laptop_wsl_vmmem_bytes`)는 `watchdog/agents-memory.ps1`이 `agents.prom`에 쓴다.

## 왜 watchdog과 따로 도나
WSL이 굳었거나 docker가 안 답할 때 `wsl.exe`·`docker stats`가 오래 걸릴 수 있다. 이것을 watchdog(1분, WSL·컨테이너 다시 띄우기 판단)에 붙이면 watchdog이 늦어질 수 있어서, WSL 안 systemd 타이머로 따로 돌린다(`oci-retry`와 같은 방식). 어느 부분이 실패해도 나머지는 쓰고 끝 코드는 항상 0이다. watchdog 판단 로직은 건드리지 않았다.

## 노트북에 걸기 (사용자·메인, 한 번)
`D:\prod\infra`가 최신이 된 뒤(main push → infra 자동 반영):
```
wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/wsl-metrics/install.sh
type C:\ProgramData\infra-metrics\wsl.prom
```
지우기는 같은 명령 끝에 `remove`. WSL에서 systemd가 켜져 있어야 한다(`oci-retry`가 이미 같은 방식).

## 시험
```
sh laptop/wsl-metrics/tests/wsl_metrics_test.sh
```
가짜 meminfo·docker·getent로 돈다(끝 줄 `결과: 통과 N, 실패 0`).
