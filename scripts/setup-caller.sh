#!/bin/bash
# Startup script for TypeScript Caller Worker VM (Debian)
# This VM hosts the central iii engine and the caller-worker

set -e
exec > /var/log/startup.log 2>&1
export HOME=/root
echo "Starting caller worker and iii engine setup..."

# 1. Update package list and install general dependencies
apt-get update -y
apt-get install -y git curl build-essential jq

# 2. Install Node.js 20
curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
apt-get install -y nodejs

# 3. Install the iii CLI globally
curl -fsSL https://install.iii.dev/iii/main/install.sh | sh
ln -sf /root/.local/bin/iii /usr/bin/iii

# 4. Clone the hiring repository to a system directory
mkdir -p /opt/caller-worker
cd /opt/caller-worker
git clone https://github.com/Alchemyst-ai/hiring.git .

# 5. Navigate to the nested worker directory and install dependencies
cd /opt/caller-worker/may-2026/devops/quickstart/workers/caller-worker
npm install

# 6. Override the central config.yaml to map directories correctly and bind externally
# We remove the inference-worker since it will run on VM 2 and connect over WebSockets.
# We set host to 0.0.0.0 and port to 8080 for iii-http.
CONFIG_PATH="/opt/caller-worker/may-2026/devops/quickstart/config.yaml"
cat > $CONFIG_PATH << 'EOF'
workers:
  - name: iii-observability
    config:
      enabled: true
      service_name: iii
      exporter: memory
      memory_max_spans: 10000
      metrics_enabled: true
      metrics_exporter: memory
      logs_enabled: true
      logs_exporter: memory
      logs_console_output: true
      sampling_ratio: 1.0
  - name: iii-queue
    config:
      adapter:
        name: builtin
  - name: iii-state
    config:
      adapter:
        name: kv
        config:
          store_method: file_based
          file_path: ./data/state_store.db
  - name: iii-http
    config:
      port: 8080
      host: 0.0.0.0
      default_timeout: 30000
      concurrency_request_limit: 1024
      cors:
        allowed_origins:
        - '*'
        allowed_methods:
        - GET
        - POST
        - PUT
        - DELETE
        - OPTIONS
  - name: caller-worker
    worker_path: /opt/caller-worker/may-2026/devops/quickstart/workers/caller-worker
EOF

# 7. Create a systemd service to run the iii engine
# The engine automatically spawns caller-worker as defined in config.yaml
cat > /etc/systemd/system/iii-engine.service << 'EOF'
[Unit]
Description=iii Orchestration Engine
After=network.target
StartLimitIntervalSec=0

[Service]
Type=simple
User=root
WorkingDirectory=/opt/caller-worker/may-2026/devops/quickstart
ExecStart=/usr/bin/iii --config /opt/caller-worker/may-2026/devops/quickstart/config.yaml
Restart=always
RestartSec=15
Environment=HOME=/root

[Install]
WantedBy=multi-user.target
EOF

# 8. Start and enable the service
systemctl daemon-reload
systemctl enable iii-engine
systemctl start iii-engine

echo "Caller worker and iii engine setup completed successfully!"
