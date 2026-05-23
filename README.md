# Distributed AI Inference Pipeline

This repository contains the infrastructure configuration and deployment scripts for a production-grade, distributed AI inference prototype on AWS. The system deploys an LLM model (Gemma-3-270m) inside a private VPC subnet and exposes a secure `/v1/chat/completions` API endpoint to the public via an Nginx reverse proxy.

---

## 1. System Architecture

```
                                    ┌───────────────────────┐
                                    │      Public User      │
                                    └───────────┬───────────┘
                                                │ (Port 8080)
                                                ▼
┌───────────────────────────────────────────────┼──────────────────────────────────────────────┐
│ AWS VPC (10.0.0.0/16)                         │                                              │
│                                               ▼                                              │
│   ┌──────────────────────────────────────────────────────────────────────────────────────┐   │
│   │ Public Subnet (10.0.2.0/24)               │                                          │   │
│   │                                           ▼                                          │   │
│   │                              ┌────────────────────────┐                              │   │
│   │                              │      API Gateway       │                              │   │
│   │                              │  (Nginx Reverse Proxy)  │                              │   │
│   │                              └────────────┬───────────┘                              │   │
│   └───────────────────────────────────────────┼──────────────────────────────────────────┘   │
│                                               │ (Port 8080 - HTTP)                           │
│                                               ▼                                              │
│   ┌───────────────────────────────────────────┼──────────────────────────────────────────┐   │
│   │ Private Subnet (10.0.1.0/24)              │                                          │   │
│   │                                           ▼                                          │   │
│   │   ┌───────────────────────────────────────┴────────┐                                 │   │
│   │   │            TypeScript Caller Worker            │                                 │   │
│   │   │        (Runs Central iii Engine Server)        │                                 │   │
│   │   └───────────────┬────────────────────────────────┘                                 │   │
│   │                   ▲ (ws://localhost:49134)                                           │   │
│   │                   │                                                                  │   │
│   │                   │ WebSocket Connections                                            │   │
│   │                   │ (Port 49134)                                                     │   │
│   │                   │                                                                  │   │
│   │   ┌───────────────┴────────────────────────────────┐                                 │   │
│   │   │             Python Inference Worker            │                                 │   │
│   │   │           (Runs Gemma causal LM model)         │                                 │   │
│   │   └────────────────────────────────────────────────┘                                 │   │
│   │                                                                                      │   │
│   └──────────────────────────────────────────────────────────────────────────────────────┘   │
└──────────────────────────────────────────────────────────────────────────────────────────────┘
```

### Components
1. **API Gateway (Public Subnet)**:
   - Run on a `t2.micro` instance with a public IP (Elastic IP).
   - Runs Nginx acting as a reverse proxy.
   - Forwards `/v1/chat/completions` requests to the TypeScript Caller Worker in the private subnet.
   - Restricts all other public traffic. Includes a `/health` endpoint for local health checks.

2. **TypeScript Caller Worker (Private Subnet)**:
   - Runs on a `t2.micro` instance inside a private subnet.
   - Runs the central `iii` orchestration engine (listening on port `49134` for WebSockets and port `8080` for HTTP API triggers).
   - Translates public HTTP requests into internal RPC signals.
   - Resolves LLM requests by triggering `inference::run_inference` registered by the Python worker.

3. **Python Inference Worker (Private Subnet)**:
   - Runs on a `t3.small` instance (2GB RAM) inside a private subnet.
   - Connects to the TypeScript worker's engine WebSocket `ws://$CALLER_IP:49134`.
   - Downloads, caches, and runs Gemma-3-270m in a Python virtual environment.
   - Exposes the function `inference::run_inference` to handle causal language modeling inference.

---

## 2. Dynamic Routing & Architecture Decisions

During implementation, we identified and resolved three design issues in the baseline assignment specifications:

### Resolving Terraform Cyclic Dependency
* **The Problem**: A naive deployment where the TypeScript worker needs the Python VM's private IP, and the Python worker needs the TypeScript VM's private IP to start up, results in a Terraform dependency cycle:
  `aws_instance.caller_worker -> aws_instance.inference_worker -> aws_instance.caller_worker`.
* **The Resolution**: By design, the `iii` engine acts as a server hub. Since the engine is run on the TypeScript VM, it naturally binds to all local interfaces on port `49134`. The Python worker acts as a client connecting *to* the TypeScript VM.
* **Implementation**: We removed the `inference_ip` parameter from `setup-caller.sh`. Only the Python worker (`setup-inference.sh`) and the API Gateway (`setup-gateway.sh`) need to know the TypeScript worker's private IP. This resolves the cyclic dependency entirely in Terraform:
  `aws_instance.inference_worker` and `aws_instance.api_gateway` depend on `aws_instance.caller_worker.private_ip`, which is a clean, acyclic graph.

### Correcting Nesting Directory Paths
* **The Problem**: The template setup scripts clone the repository to `/opt/caller-worker` and `/opt/inference-worker` but try to run commands as if the source code resides at those root directories. However, the workers reside inside `may-2026/devops/quickstart/workers/[worker-name]`.
* **The Resolution**: We corrected the working directories and service definition paths in `setup-caller.sh` and `setup-inference.sh` to ensure `npm install`, `pip install`, and systemd service environments point to the correct subfolders.

### Multi-Interface Binding
* **The Problem**: The default configuration file `config.yaml` binds `iii-http` to `127.0.0.1`. If deployed unchanged, the API gateway VM would receive "Connection Refused" errors when attempting to proxy traffic to the TypeScript VM.
* **The Resolution**: Our `setup-caller.sh` script dynamically rewrites `config.yaml` to bind `iii-http` to `0.0.0.0` (all interfaces) and exposes port `8080`, allowing the Nginx proxy to successfully pass requests.

---

## 3. Directory Layout

The finalized deployment configuration is structured as follows:

```
devops-assignment/
├── README.md                # This documentation
├── .gitignore               # Ignored terraform and key files
├── terraform/               # Infrastructure as Code configuration
│   ├── main.tf              # AWS provider setup
│   ├── variables.tf         # Key variables and AMI queries
│   ├── vpc.tf               # Network topology (VPC, subnets, IGW, NAT)
│   ├── security.tf          # Firewalls and security groups
│   ├── ec2.tf               # Virtual machine configurations
│   └── outputs.tf           # Prints public IP and private IPs
└── scripts/                 # Bootstrap automation scripts
    ├── setup-gateway.sh     # Bootstraps API Gateway with Nginx
    ├── setup-caller.sh      # Bootstraps TS VM with Node.js and the iii engine
    └── setup-inference.sh   # Bootstraps Python VM with venv and Gemma model
```

---

## 4. How to Deploy

### Step 1: Clone and Prepare
Make sure you have your AWS CLI configured with appropriate credentials on your local machine.

1. Ensure you have an SSH key pair created in AWS called `devops-assignment` (or override this variable in `variables.tf`).
   ```bash
   aws ec2 create-key-pair --key-name devops-assignment --query 'KeyMaterial' --output text > devops-assignment.pem
   chmod 400 devops-assignment.pem
   ```

### Step 2: Initialize and Deploy Terraform
1. Navigate to the terraform directory:
   ```bash
   cd terraform
   ```
2. Initialize Terraform and download the required AWS provider:
   ```bash
   terraform init
   ```
3. Run planning to review the resources being created:
   ```bash
   terraform plan
   ```
4. Deploy the infrastructure:
   ```bash
   terraform apply -auto-approve
   ```
5. Note the outputs shown at the end of execution:
   - `api_gateway_public_ip`
   - `caller_worker_private_ip`
   - `inference_worker_private_ip`

---

## 5. Verification & Testing

Wait 3-5 minutes after `terraform apply` finishes. The VMs need time to run the startup script, clone the repository, download Node/Python dependencies, and fetch the Gemma-3 model weights (~270MB).

### Check VM Statuses
If you need to debug or check the boot status:
1. SSH into the Public API Gateway:
   ```bash
   ssh -i devops-assignment.pem admin@<api_gateway_public_ip>
   ```
2. Check Nginx logs:
   ```bash
   tail -f /var/log/nginx/error.log
   ```
3. Use the Gateway as a bastion to SSH into private nodes (using their private IPs):
   ```bash
   ssh -i devops-assignment.pem -J admin@<api_gateway_public_ip> admin@<caller_worker_private_ip>
   # Check iii engine logs:
   journalctl -u iii-engine -f
   ```
   ```bash
   ssh -i devops-assignment.pem -J admin@<api_gateway_public_ip> admin@<inference_worker_private_ip>
   # Check python inference logs:
   journalctl -u inference-worker -f
   ```

### Validate API Request
Test the end-to-end configuration from your local machine using the public gateway IP:

```bash
curl -X POST http://<api_gateway_public_ip>:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "messages": [
      {
        "role": "user",
        "content": "Why is the sky blue?"
      }
    ]
  }'
```

Expected JSON response:
```json
{
  "choices": [
    {
      "message": {
        "role": "assistant",
        "content": "... [Gemma-3 generated explanation] ..."
      }
    }
  ]
}
```

---

## 6. Security Hardening Details

- **Isolation**: Only the API Gateway is exposed to the public Internet. Both workers reside in a private subnet and have no public IPs. They route outbound traffic (like downloading packages or model files) securely through a NAT Gateway.
- **Least Privilege Firewalls**:
  - The API Gateway only accepts SSH (`22`) and HTTP (`8080`) from the public Internet.
  - The Private workers only accept SSH (`22`) and general traffic from within the VPC's CIDR (`10.0.0.0/16`). They are completely inaccessible from the outside.

---

## 7. Scaling and Production Planning

For a high-traffic production system:
1. **Application Load Balancers (ALB)**:
   - Expose an ALB to the public, distributing traffic to multiple API Gateway instances.
   - Use a private ALB to distribute RPC and trigger traffic across multiple TypeScript Caller Workers.
2. **Auto Scaling Groups (ASGs)**:
   - Wrap Gateway and Caller workers in ASGs based on CPU utilization.
   - Wrap Python workers in a custom ASG that scales based on GPU utilization, request queue depth, or active WebSocket connection counts.
3. **Multi-Availability Zone (Multi-AZ) Setup**:
   - Split private subnets across multiple AZs (e.g., `us-east-1a`, `us-east-1b`, `us-east-1c`) to ensure high availability if an AWS zone experiences an outage.
4. **Model Delivery Optimization**:
   - Cache model weights in a private Amazon S3 bucket within the VPC or mount an Amazon EFS (Elastic File System) volume pre-loaded with the model to minimize boot times.
# Devops-assignment
