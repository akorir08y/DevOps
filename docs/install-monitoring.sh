#!/usr/bin/env bash
set -euo pipefail

APP_NAME="${APP_NAME:-app}"
WEBHOOK_URL="${WEBHOOK_URL:-https://requestbin-url/webhook}"
NODE_EXPORTER_VERSION="${NODE_EXPORTER_VERSION:-1.8.2}"
PROMETHEUS_VERSION="${PROMETHEUS_VERSION:-2.54.1}"
ALERTMANAGER_VERSION="${ALERTMANAGER_VERSION:-0.28.1}"

echo "==> 1. Ensuring 1G swapfile is active..."
if ! swapon --show | grep -q "/swapfile"; then
  if [ ! -f /swapfile ]; then
    sudo fallocate -l 1G /swapfile
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile
  fi
  sudo swapon /swapfile
fi
if ! grep -q "^/swapfile " /etc/fstab; then
  echo "/swapfile none swap sw 0 0" | sudo tee -a /etc/fstab >/dev/null
fi

echo "==> 2. Installing Node Exporter (${NODE_EXPORTER_VERSION})..."
id -u node_exporter >/dev/null 2>&1 || sudo useradd --no-create-home --shell /bin/false node_exporter
cd /tmp
curl -sSfL "https://github.com/prometheus/node_exporter/releases/download/v${NODE_EXPORTER_VERSION}/node_exporter-${NODE_EXPORTER_VERSION}.linux-amd64.tar.gz" -o node_exporter.tar.gz
tar -xzf node_exporter.tar.gz
sudo cp "node_exporter-${NODE_EXPORTER_VERSION}.linux-amd64/node_exporter" /usr/local/bin/
sudo chown node_exporter:node_exporter /usr/local/bin/node_exporter
rm -rf "node_exporter-${NODE_EXPORTER_VERSION}.linux-amd64" node_exporter.tar.gz

sudo tee /etc/systemd/system/node_exporter.service >/dev/null <<'EOF'
[Unit]
Description=Prometheus Node Exporter
After=network.target

[Service]
User=node_exporter
Group=node_exporter
Type=simple
ExecStart=/usr/local/bin/node_exporter --web.listen-address=127.0.0.1:9100
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

echo "==> 3. Installing Prometheus (${PROMETHEUS_VERSION})..."
id -u prometheus >/dev/null 2>&1 || sudo useradd --no-create-home --shell /bin/false prometheus
sudo mkdir -p /etc/prometheus /etc/prometheus/rules /var/lib/prometheus
cd /tmp
curl -sSfL "https://github.com/prometheus/prometheus/releases/download/v${PROMETHEUS_VERSION}/prometheus-${PROMETHEUS_VERSION}.linux-amd64.tar.gz" -o prometheus.tar.gz
tar -xzf prometheus.tar.gz
sudo cp "prometheus-${PROMETHEUS_VERSION}.linux-amd64/prometheus" "prometheus-${PROMETHEUS_VERSION}.linux-amd64/promtool" /usr/local/bin/
rm -rf "prometheus-${PROMETHEUS_VERSION}.linux-amd64" prometheus.tar.gz

sudo tee /etc/prometheus/prometheus.yml >/dev/null <<'EOF'
global:
  scrape_interval: 15s
  evaluation_interval: 15s

alerting:
  alertmanagers:
    - static_configs:
        - targets: ["127.0.0.1:9093"]

rule_files:
  - "/etc/prometheus/rules/*.yml"

scrape_configs:
  - job_name: "prometheus"
    static_configs:
      - targets: ["127.0.0.1:9090"]

  - job_name: "node_exporter"
    static_configs:
      - targets: ["127.0.0.1:9100"]
EOF

sudo tee /etc/prometheus/rules/vm_alerts.yml >/dev/null <<'EOF'
groups:
  - name: vm_alerts
    rules:
      - alert: PrometheusTargetDown
        expr: up == 0
        for: 1m
        labels:
          severity: critical
        annotations:
          summary: "Prometheus scrape target down"
          description: "Target {{ $labels.job }} ({{ $labels.instance }}) has been unreachable for 1 minute."

      - alert: HighCpuUsage
        expr: 100 - (avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[2m])) * 100) > 85
        for: 2m
        labels:
          severity: warning
        annotations:
          summary: "High CPU usage detected"
          description: "CPU usage on {{ $labels.instance }} is above 85%."

      - alert: HighRootDiskUsage
        expr: (100 - ((node_filesystem_avail_bytes{mountpoint="/"} * 100) / node_filesystem_size_bytes{mountpoint="/"})) > 85
        for: 2m
        labels:
          severity: warning
        annotations:
          summary: "High root disk usage detected"
          description: "Root filesystem usage on {{ $labels.instance }} is above 85%."
EOF

sudo chown -R prometheus:prometheus /etc/prometheus /var/lib/prometheus

sudo tee /etc/systemd/system/prometheus.service >/dev/null <<'EOF'
[Unit]
Description=Prometheus Monitoring Server
After=network.target

[Service]
User=prometheus
Group=prometheus
Type=simple
ExecStart=/usr/local/bin/prometheus \
  --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus \
  --web.listen-address=127.0.0.1:9090
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

echo "==> 4. Installing Alertmanager (${ALERTMANAGER_VERSION})..."
id -u alertmanager >/dev/null 2>&1 || sudo useradd --no-create-home --shell /bin/false alertmanager
sudo mkdir -p /etc/alertmanager /var/lib/alertmanager
cd /tmp
curl -sSfL "https://github.com/prometheus/alertmanager/releases/download/v${ALERTMANAGER_VERSION}/alertmanager-${ALERTMANAGER_VERSION}.linux-amd64.tar.gz" -o alertmanager.tar.gz
tar -xzf alertmanager.tar.gz
sudo cp "alertmanager-${ALERTMANAGER_VERSION}.linux-amd64/alertmanager" "alertmanager-${ALERTMANAGER_VERSION}.linux-amd64/amtool" /usr/local/bin/
rm -rf "alertmanager-${ALERTMANAGER_VERSION}.linux-amd64" alertmanager.tar.gz

sudo tee /etc/alertmanager/alertmanager.yml >/dev/null <<EOF
global:
  resolve_timeout: 5m

route:
  group_by: ["alertname", "severity"]
  group_wait: 15s
  group_interval: 2m
  repeat_interval: 1h
  receiver: "default-webhook"

receivers:
  - name: "default-webhook"
    webhook_configs:
      - url: "${WEBHOOK_URL}"
        send_resolved: true
EOF

sudo chown -R alertmanager:alertmanager /etc/alertmanager /var/lib/alertmanager

sudo tee /etc/systemd/system/alertmanager.service >/dev/null <<'EOF'
[Unit]
Description=Prometheus Alertmanager
After=network.target

[Service]
User=alertmanager
Group=alertmanager
Type=simple
ExecStart=/usr/local/bin/alertmanager \
  --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager \
  --web.listen-address=127.0.0.1:9093
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

echo "==> 5. Tuning Grafana (if installed)..."
if [ -f /etc/grafana/grafana.ini ]; then
  if grep -q "^\[plugins\]" /etc/grafana/grafana.ini; then
    if grep -q "^check_for_updates" /etc/grafana/grafana.ini; then
      sudo sed -i "s/^check_for_updates.*/check_for_updates = false/" /etc/grafana/grafana.ini
    else
      sudo sed -i "/^\[plugins\]/a check_for_updates = false" /etc/grafana/grafana.ini
    fi
  else
    printf "\n[plugins]\ncheck_for_updates = false\n" | sudo tee -a /etc/grafana/grafana.ini >/dev/null
  fi
fi

echo "==> 6. Reloading systemd and starting services..."
sudo systemctl daemon-reload
sudo systemctl enable --now node_exporter prometheus alertmanager
if systemctl list-unit-files | grep -q "^grafana-server\.service"; then
  sudo systemctl enable --now grafana-server
fi

echo "Monitoring installation complete."