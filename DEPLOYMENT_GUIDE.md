# Beginner's Deployment Guide (Step-by-Step)

This guide is designed for absolute beginners. Even if you have never used AWS, Terraform, or a command line terminal before, this document will guide you through exactly how to deploy, test, and destroy the AI inference pipeline.

---

## What is this project?
This folder contains the blueprints to build an AI chatbot assistant in the cloud. It sets up 3 virtual servers (computers) inside a secure cloud network:
1. **API Gateway**: The "front door" public computer. It receives your messages from the internet and hands them to the TypeScript worker.
2. **TypeScript Worker**: A private server that converts your message into a format the AI model understands.
3. **Python Worker**: A private server that loads a small AI brain (Gemma-3-270m) and generates the chatbot's answer.

Only the Gateway is connected to the public internet. The other two servers are completely locked down and hidden for security.

---

## Table of Contents
1. [Prerequisites: Tools to Install](#1-prerequisites-tools-to-install)
2. [Step 1: Set Up your AWS Cloud Account](#step-1-set-up-your-aws-cloud-account)
3. [Step 2: Install your AWS Access Keys](#step-2-install-your-aws-access-keys)
4. [Step 3: Create and Register an SSH Security Key](#step-3-create-and-register-an-ssh-security-key)
5. [Step 4: Deploy the Pipeline using Terraform](#step-4-deploy-the-pipeline-using-terraform)
6. [Step 5: Verify & Send your first Chat Message](#step-5-verify--send-your-first-chat-message)
7. [Step 6: Clean Up (Destroy the resources)](#step-6-clean-up-destroy-the-resources)

---

## 1. Prerequisites: Tools to Install
Before you begin, download and install these three free programs on your laptop:

1. **Git** (for version control):
   * Download from: [https://git-scm.com/downloads](https://git-scm.com/downloads) (Click next-next-next to install defaults).
2. **AWS CLI** (to connect your computer to AWS):
   * Download from: [https://aws.amazon.com/cli/](https://aws.amazon.com/cli/) (Download the Windows MSI installer).
3. **Terraform** (to build the cloud servers automatically):
   * Download from: [https://developer.hashicorp.com/terraform/downloads](https://developer.hashicorp.com/terraform/downloads)
   * *Windows Note*: Download the ZIP, extract it, and copy `terraform.exe` into a folder that is in your system's PATH, or put it directly inside the `devops-assignment/terraform/` directory to make it easy to run.

---

## Step 1: Set Up your AWS Cloud Account
1. Open your browser and go to **[https://aws.amazon.com](https://aws.amazon.com)**.
2. Click **Create an AWS Account** (top-right).
3. Enter your email, set a password, and add a payment card.
   * *Note*: AWS requires a card to verify your identity. You will **not** be charged. The services we use fit within AWS's **Free Tier** limits.
4. Select the **Basic Support (Free)** plan.

---

## Step 2: Install your AWS Access Keys
To allow your computer's terminal to build servers in your AWS account, you must generate a set of access keys:

### A. Create an IAM Admin User
1. Log into your new AWS Console.
2. Search for **IAM** in the top search bar and click it.
3. On the left menu, click **Users**, then click **Create user** (top-right).
4. Enter name: `devops-admin`.
5. Check **"Provide user access to the AWS Management Console"**.
6. On the permissions page, click **Attach policies directly**, search for **`AdministratorAccess`**, check the box next to it, and click **Next**.
7. Click **Create user**.
8. Download the `.csv` file containing your login credentials. Log out of your main account, and log back in using this new `devops-admin` account.

### B. Generate Access Keys
1. In the IAM dashboard, click **Users**, then click on your username (`devops-admin`).
2. Go to the **Security credentials** tab.
3. Scroll down to **Access keys** and click **Create access key**.
4. Choose **Command Line Interface (CLI)**, check the safety box, and click **Next**.
5. Click **Create access key** and download the `.csv` file. Keep this file safe!

### C. Configure AWS on your Computer
1. Open **PowerShell** (Windows) or **Terminal** (Mac/Linux).
2. Type the following command and press Enter:
   ```bash
   aws configure
   ```
3. Enter the details when prompted:
   * **AWS Access Key ID**: (Copy from your downloaded CSV)
   * **AWS Secret Access Key**: (Copy from your downloaded CSV)
   * **Default region name**: `us-east-1`
   * **Default output format**: `json`
4. Verify it works by typing:
   ```bash
   aws sts get-caller-identity
   ```
   If it prints your account ID, your connection is successful!

---

## Step 3: Create and Register an SSH Security Key
An SSH key is a secure digital key used to log into your cloud servers safely.

1. Open your terminal and run:
   ```bash
   ssh-keygen -t rsa -b 4096 -f "$HOME/.ssh/devops-assignment" -N ""
   ```
   *(This creates a public key file named `devops-assignment.pub` in your system).*

2. Register this public key with AWS so it can install it on your servers:
   ```bash
   aws ec2 import-key-pair --key-name "devops-assignment" --public-key-material fileb://~/.ssh/devops-assignment.pub --region us-east-1
   ```

---

## Step 4: Deploy the Pipeline using Terraform
Now, we will command Terraform to read our blueprints and automatically launch the network, firewall rules, and virtual servers in AWS.

1. Open your terminal and enter the project's terraform directory:
   ```powershell
   cd "e:\Inte ass\devops-assignment\terraform"
   ```
2. Run the initialization command (downloads provider files):
   ```powershell
   terraform init
   ```
3. Run the deployment command:
   ```powershell
   terraform apply
   ```
4. Read the output on your screen. It will list what servers it is going to build. Scroll to the bottom, type **`yes`**, and press Enter.
5. Wait **3 to 5 minutes** for the creation to finish. When done, it will output:
   ```text
   api_gateway_public_ip = "54.XX.XX.XX" (A public IP)
   caller_worker_private_ip = "10.0.1.XX"
   inference_worker_private_ip = "10.0.1.YY"
   ```
   **Save the `api_gateway_public_ip` value.** This is your Gateway IP.

---

## Step 5: Verify & Send your first Chat Message
Once Terraform finishes, the servers are running, but they need **10–15 minutes** to download package runtimes, clone the project code, and pull down the AI model brain (~270MB). 

Go grab a coffee, then come back to verify:

### 1. Health Status Test
In your terminal, run this command (replace `54.XX.XX.XX` with your actual gateway public IP):
```bash
curl http://54.XX.XX.XX:8080/health
```
*Expected output:*
```json
{"status":"ok","gateway":"running"}
```

### 2. Chat Completions Test
Ask the AI model a question by running:
```bash
curl -X POST http://54.XX.XX.XX:8080/v1/chat/completions -H "Content-Type: application/json" -d "{\"messages\": [{\"role\": \"user\", \"content\": \"Why is the sky blue?\"}]}"
```
*Expected response format:*
```json
{
  "choices": [
    {
      "message": {
        "role": "assistant",
        "content": "The sky is blue because of a phenomenon called Rayleigh scattering..."
      },
      "finish_reason": "stop"
    }
  ]
}
```
If you get a response, your pipeline is successfully running!

---

## Step 6: Clean Up (Destroy the resources)
AWS charges for servers by the hour. To avoid running up a bill on your AWS Free Tier account, destroy the servers when you are finished testing:

1. In your terminal, make sure you are in the `terraform` directory:
   ```powershell
   cd "e:\Inte ass\devops-assignment\terraform"
   ```
2. Run the cleanup command:
   ```powershell
   terraform destroy
   ```
3. Type **`yes`** when prompted and press Enter.
4. After 2-3 minutes, all servers, networks, and firewalls will be safely deleted from your AWS account, guaranteeing zero charges!
