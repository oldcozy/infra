#!/bin/sh
# OCI 자리 잡기 재시도를 WSL systemd 타이머로 건다. root 로 돌린다.
#   wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/oci-retry/install.sh
# 지우기:
#   wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/oci-retry/install.sh remove
set -eu

UNIT=infra-oci-retry
OCI_VERSION=2.193.0
INTERVAL=${OCI_RETRY_INTERVAL:-5min}

[ "$(id -u)" -eq 0 ] || { echo "root 로 돌린다(wsl -u root)" >&2; exit 2; }

if [ "${1:-}" = "remove" ]; then
  systemctl disable --now "$UNIT.timer" 2>/dev/null || true
  rm -f "/etc/systemd/system/$UNIT.service" "/etc/systemd/system/$UNIT.timer"
  systemctl daemon-reload
  echo "지웠다: $UNIT 타이머·서비스 (~/.oci 와 기록은 그대로 둠)"
  exit 0
fi

here=$(cd "$(dirname "$0")" && pwd)
run_user=${OCI_RUN_USER:-$(getent passwd 1000 | cut -d: -f1)}
[ -n "$run_user" ] || { echo "WSL 보통 사용자를 못 찾았다. OCI_RUN_USER=이름 을 준다" >&2; exit 2; }
home=$(getent passwd "$run_user" | cut -d: -f6)
[ -f "$home/.oci/config" ] || { echo "$home/.oci/config 가 없다. setup-key.sh 를 먼저 돌린다" >&2; exit 2; }

venv="$home/.local/share/infra-oci/venv"
state="$home/.local/state/infra-oci"

if ! python3 -c 'import venv, ensurepip' 2>/dev/null; then
  echo "python3-venv 설치"
  apt-get update -qq
  apt-get install -y -qq python3-venv
fi

as_user() { runuser -u "$run_user" -- "$@"; }

as_user mkdir -p "$(dirname "$venv")" "$state"
[ -x "$venv/bin/python" ] || as_user python3 -m venv "$venv"
as_user "$venv/bin/python" -m pip install -q "oci==$OCI_VERSION"
as_user "$venv/bin/python" -c 'import oci; print("oci", oci.__version__)'

cat > "/etc/systemd/system/$UNIT.service" <<EOF
[Unit]
Description=OCI 무료 ARM 서버(infra-monitor) 자리 잡기 한 번 시도
ConditionPathExists=!$state/created
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
User=$run_user
ExecStart=$venv/bin/python $here/oci_retry.py
TimeoutStartSec=300
# 끝 코드 2(사람이 봐야 하는 문제)도 타이머는 계속 돈다. 기록은 retry.log 에.
SuccessExitStatus=2
EOF

cat > "/etc/systemd/system/$UNIT.timer" <<EOF
[Unit]
Description=OCI 자리 잡기 재시도 ($INTERVAL 마다)

[Timer]
OnBootSec=2min
OnUnitActiveSec=$INTERVAL
RandomizedDelaySec=45
AccuracySec=15

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now "$UNIT.timer"

echo "지금 한 번 시도:"
systemctl start "$UNIT.service" || true
tail -n 3 "$state/retry.log" 2>/dev/null || echo "(기록 없음: journalctl -u $UNIT -n 20 로 확인)"
echo "걸었다: $INTERVAL 마다. 기록 $state/retry.log"
