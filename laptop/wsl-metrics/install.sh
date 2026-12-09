#!/bin/sh
# WSL 안쪽 지표(wsl-metrics.sh)를 WSL systemd 타이머로 1분마다 돌린다. root 로 돌린다(docker stats 때문).
#   wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/wsl-metrics/install.sh
# 지우기:
#   wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/wsl-metrics/install.sh remove
# watchdog(Windows 예약 작업)과 따로 도는 것이 일부러다: 이 지표가 실패해도 watchdog 일에 영향이 없다.
set -eu

UNIT=infra-wsl-metrics
INTERVAL=${WSL_METRICS_INTERVAL:-1min}

[ "$(id -u)" -eq 0 ] || { echo "root 로 돌린다(wsl -u root)" >&2; exit 2; }

if [ "${1:-}" = "remove" ]; then
  systemctl disable --now "$UNIT.timer" 2>/dev/null || true
  rm -f "/etc/systemd/system/$UNIT.service" "/etc/systemd/system/$UNIT.timer"
  systemctl daemon-reload
  echo "지웠다: $UNIT 타이머·서비스 (wsl.prom 은 그대로 둠, 지우려면 C:\\ProgramData\\infra-metrics\\wsl.prom)"
  exit 0
fi

here=$(cd "$(dirname "$0")" && pwd)
[ -d /mnt/c/ProgramData/infra-metrics ] || { echo "/mnt/c/ProgramData/infra-metrics 가 없다. laptop/install-exporter.cmd 를 먼저" >&2; exit 2; }

cat > "/etc/systemd/system/$UNIT.service" <<EOT
[Unit]
Description=WSL 안쪽 지표(메모리·컨테이너 메모리·DNS)를 textfile 로 쓴다

[Service]
Type=oneshot
ExecStart=/bin/sh $here/wsl-metrics.sh
TimeoutStartSec=60
Nice=10
EOT

cat > "/etc/systemd/system/$UNIT.timer" <<EOT
[Unit]
Description=WSL 안쪽 지표 ($INTERVAL 마다)

[Timer]
OnBootSec=1min
OnUnitActiveSec=$INTERVAL
AccuracySec=5

[Install]
WantedBy=timers.target
EOT

systemctl daemon-reload
systemctl enable --now "$UNIT.timer"
systemctl start "$UNIT.service" || true
echo "걸었다: $INTERVAL 마다. 확인: cat /mnt/c/ProgramData/infra-metrics/wsl.prom"
