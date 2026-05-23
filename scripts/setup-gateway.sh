#!/bin/bash
# Startup script for API Gateway VM (Debian)
# Configures Nginx to reverse proxy traffic to the TypeScript worker

set -e
exec > /var/log/startup.log 2>&1
echo "Starting API Gateway setup..."

# 1. Inject Caller Worker private IP
CALLER_IP="${caller_ip}"
echo "TypeScript caller worker private IP: $CALLER_IP"

# 2. Update and install Nginx
apt-get update -y
apt-get install -y nginx curl

# 3. Create Nginx site configuration
cat > /etc/nginx/sites-available/api-gateway << EOF
server {
    listen 8080;

    # Health check for the gateway itself
    location /health {
        return 200 '{"status":"ok","gateway":"running"}';
        add_header Content-Type application/json;
    }

    # Reverse proxy configuration for the chat completions API
    location /v1/chat/completions {
        proxy_pass http://$CALLER_IP:8080;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;

        # Keep-alive options
        proxy_set_header Connection "";
        
        # Increase timeout options since LLM generation takes time
        proxy_read_timeout 120s;
        proxy_connect_timeout 10s;
    }
}
EOF

# 4. Enable configuration and remove default
ln -sf /etc/nginx/sites-available/api-gateway /etc/nginx/sites-enabled/api-gateway
rm -f /etc/nginx/sites-enabled/default

# 5. Validate syntax and restart Nginx
nginx -t
systemctl restart nginx
systemctl enable nginx

echo "API Gateway setup completed successfully!"
