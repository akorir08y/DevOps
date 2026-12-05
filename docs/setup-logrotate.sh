#!/usr/bin/env bash
set -euo pipefail

APP_NAME="${APP_NAME:-app}"
LOG_DIR="${LOG_DIR:-/var/log/${APP_NAME}}"
LOG_OWNER="${LOG_OWNER:-$USER}"
LOG_GROUP="${LOG_GROUP:-adm}"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1/api/health}"

echo "==> 1. Creating log directory (${LOG_DIR})..."
sudo mkdir -p "${LOG_DIR}"
sudo chown "${LOG_OWNER}:${LOG_GROUP}" "${LOG_DIR}"
sudo chmod 750 "${LOG_DIR}"

echo "==> 2. Installing healthcheck script (/usr/local/bin/${APP_NAME}-healthcheck.sh)..."
sudo tee "/usr/local/bin/${APP_NAME}-healthcheck.sh" >/dev/null <<EOF
#!/usr/bin/env bash
set -euo pipefail
TIMESTAMP="\$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
if curl -fsS --max-time 10 "${HEALTH_URL}" >/dev/null; then
  echo "\${TIMESTAMP} OK ${HEALTH_URL}" >> "${LOG_DIR}/healthcheck.log"
else
  echo "\${TIMESTAMP} FAIL ${HEALTH_URL}" >> "${LOG_DIR}/healthcheck.log"
  exit 1
fi
EOF
sudo chmod 755 "/usr/local/bin/${APP_NAME}-healthcheck.sh"

echo "==> 3. Installing systemd healthcheck service and timer..."
sudo tee "/etc/systemd/system/${APP_NAME}-healthcheck.service" >/dev/null <<EOF
[Unit]
Description=${APP_NAME} periodic healthcheck
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/${APP_NAME}-healthcheck.sh
EOF

sudo tee "/etc/systemd/system/${APP_NAME}-healthcheck.timer" >/dev/null <<EOF
[Unit]
Description=Run ${APP_NAME} healthcheck every 5 minutes

[Timer]
OnBootSec=1m
OnUnitActiveSec=5m
AccuracySec=30s

[Install]
WantedBy=timers.target
EOF

echo "==> 4. Configuring logrotate (/etc/logrotate.d/${APP_NAME})..."
sudo tee "/etc/logrotate.d/${APP_NAME}" >/dev/null <<EOF
${LOG_DIR}/*.log {
    daily
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
    create 0640 ${LOG_OWNER} ${LOG_GROUP}
}
EOF
sudo chmod 644 "/etc/logrotate.d/${APP_NAME}"

echo "==> 5. Validating logrotate config and enabling timer..."
sudo logrotate -d "/etc/logrotate.d/${APP_NAME}"
sudo systemctl daemon-reload
sudo systemctl enable --now "${APP_NAME}-healthcheck.timer"
sudo systemctl enable --now logrotate.timer 2>/dev/null || true

echo "Healthcheck timer and logrotate configured for ${LOG_DIR}/*.log."