# Full-Stack Cloud Deployment & Observability Pipeline (Tasks 1–7)

End-to-end DevOps implementation deploying a containerized Flask + PostgreSQL application to a Terraform-provisioned cloud Linux VM (`<VM_HOST>`), complete with automated security gates, GitHub Actions CI/CD, Prometheus/Grafana observability, Alertmanager notifications, and log rotation.

## Table of Contents
- [Architecture](#architecture)
- [Prerequisites & Variables](#prerequisites--variables)
- [Implementation Summary (Tasks 1–7)](#implementation-summary-tasks-17)
- [Verification & Operations](#verification--operations)
- [Repository Hygiene](#repository-hygiene)

---

## Architecture

| Layer | Component | Endpoint / Location |
| :--- | :--- | :--- |
| **Reverse Proxy** | Nginx | `http://<VM_HOST>:80` |
| **Application** | Flask + Gunicorn | `127.0.0.1:8000` (`/opt/<APP_NAME>`) |
| **Database** | PostgreSQL (`<DB_NAME>`) | `127.0.0.1:5432` |
| **Metrics & Scrape** | Node Exporter + Prometheus | `127.0.0.1:9100` / `127.0.0.1:9090` |
| **Alerting** | Alertmanager | `127.0.0.1:9093` |
| **Dashboards** | Grafana (via SSH tunnel) | `127.0.0.1:3000` -> `localhost:4000` |

---

## Prerequisites & Variables

Configure the following secrets and variables in GitHub Actions (and `.env` locally) before running deployments:

| Type | Name | Description | Example / Placeholder |
| :--- | :--- | :--- | :--- |
| **Secret** | `<CLOUD_CREDENTIALS>` | Cloud service principal / auth JSON | `{"clientId": "..."}` |
| **Secret** | `<VM_SSH_PRIVATE_KEY>` | Private SSH key for deployment user | `-----BEGIN OPENSSH PRIVATE KEY-----` |
| **Variable** | `<VM_HOST>` | Public IP or hostname of target VM | `<VM_HOST>` |
| **Variable** | `<VM_USER>` | Non-root SSH user on target VM | `<VM_USER>` |
| **Variable** | `<SSH_PORT>` | Custom SSH port | `<SSH_PORT>` |
| **Variable** | `<STORAGE_ACCOUNT>` | Object storage account name | `<STORAGE_ACCOUNT>` |
| **Variable** | `<STORAGE_CONTAINER>` | Release artifact container name | `<STORAGE_CONTAINER>` |

> **Security Note:** Never commit `.env` files, private SSH keys, cloud credentials, or live webhook/chat URLs to version control.

---

## Implementation Summary (Tasks 1–7)

### Task 1 & 2: Flask Application & PostgreSQL Integration
1. Built the Flask application (`app.py`) with healthcheck endpoints and PostgreSQL (`<DB_NAME>`) schema initialization (`schema.sql`).
2. Verified local execution in a Python virtual environment (`venv`) prior to containerization.

### Task 3: Containerization (`Docker`)
1. Packaged the runtime environment in `Dockerfile` using Gunicorn (`127.0.0.1:8000`) behind Nginx (`port 80`).

### Task 4 & 5: Cloud Storage & Infrastructure as Code (`Terraform`)
1. Provisioned the cloud VM (`<VM_NAME>`), firewall rules (`<SSH_PORT>`, `80`), and blob storage (`<STORAGE_ACCOUNT>/<STORAGE_CONTAINER>`) using Terraform:

   ```bash
   terraform init
   terraform plan -out=tfplan
   terraform apply tfplan
   ```

### Task 6: Security Gates & CI/CD (GitHub Actions)

    Configured automated security and test checks on every push:

    ```bash
    pytest -v
    bandit -r app.py -ll
    pip-audit -r requirements.txt
    gitleaks detect --source . -v
    ```

    Packaged release-<COMMIT_SHA>.tar.gz, uploaded it to <STORAGE_CONTAINER>, deployed to /opt/<APP_NAME> via SSH (<SSH_PORT>), restarted <APP_SERVICE> and nginx, and executed a post-deploy HTTP smoke test.

### Task 7: Monitoring, Alerting, Log Rotation & Runbook

    VM Resource Stability: Enabled a 1G swapfile (/swapfile) and disabled background Grafana plugin update checks (check_for_updates = false) to prevent OOM stalls and SQLITE_BUSY locks on low-memory VMs.

    Prometheus & Alert Rules: Configured node_exporter and prometheus with alert rules (PrometheusTargetDown, HighCpuUsage, HighRootDiskUsage).

    Grafana Dashboard (1860): Connected Prometheus (http://127.0.0.1:9090) and imported Node Exporter Full (1860) with 1m auto-refresh.

    Alertmanager: Configured /etc/alertmanager/alertmanager.yml with webhook_configs (<WEBHOOK_URL>, send_resolved: true) and verified end-to-end alert dispatch.

    Log Rotation: Configured /etc/logrotate.d/<APP_NAME> with daily, rotate 7, compress, and copytruncate for application, Gunicorn, and healthcheck logs.

#### Verification & Operations
Open Local SSH Tunnel for Grafana & Prometheus

```bash

ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=15 \
  -L 127.0.0.1:4000:127.0.0.1:3000 \
  -L 127.0.0.1:9090:127.0.0.1:9090 \
  -p <SSH_PORT> <VM_USER>@<VM_HOST>
  ```

#### Health, Alerting & Logrotate Check

```bash

ssh -p <SSH_PORT> <VM_USER>@<VM_HOST> '
set -euo pipefail
curl -fsS [http://127.0.0.1/api/health](http://127.0.0.1/api/health) && echo ""
curl -fsS [http://127.0.0.1:9090/api/v1/rules](http://127.0.0.1:9090/api/v1/rules) | grep -o "\"name\":\"[^\"]*\"" || true
curl -fsS [http://127.0.0.1:9093/-/healthy](http://127.0.0.1:9093/-/healthy) && echo "Alertmanager healthy"
sudo logrotate -d /etc/logrotate.d/<APP_NAME>
'
```