# ── VM 1: TypeScript Caller Worker ──────────────────────────────────────────
resource "aws_instance" "caller_worker" {
  ami                         = data.aws_ami.debian.id
  instance_type               = "t2.micro" # Free tier eligible
  key_name                    = var.key_name
  subnet_id                   = aws_subnet.private.id # Private subnet
  vpc_security_group_ids      = [aws_security_group.workers.id]
  associate_public_ip_address = true

  root_block_device {
    volume_size = 10
  }

  # This VM runs the central iii engine and the TS caller-worker.
  # We break the cyclic dependency by using a static script here (no reference to inference_worker).
  user_data = file("${path.module}/../scripts/setup-caller.sh")

  tags = {
    Name = "caller-worker"
  }
}

# ── VM 2: Python Inference Worker ──────────────────────────────────────────
resource "aws_instance" "inference_worker" {
  ami                         = data.aws_ami.debian.id
  instance_type               = "t2.micro" # Free tier eligible
  key_name                    = var.key_name
  subnet_id                   = aws_subnet.private.id # Private subnet
  vpc_security_group_ids      = [aws_security_group.workers.id]
  associate_public_ip_address = true

  root_block_device {
    volume_size = 20 # 20GB for the Gemma-3 model
  }

  # We inject the caller-worker's private IP so the Python worker can connect to the iii engine.
  user_data = templatefile("${path.module}/../scripts/setup-inference.sh", {
    caller_ip = aws_instance.caller_worker.private_ip
  })

  tags = {
    Name = "inference-worker"
  }
}

# ── VM 3: API Gateway ──────────────────────────────────────────────────────
resource "aws_instance" "api_gateway" {
  ami                         = data.aws_ami.debian.id
  instance_type               = "t2.micro" # Free tier eligible
  key_name                    = var.key_name
  subnet_id                   = aws_subnet.public.id # Public subnet
  vpc_security_group_ids      = [aws_security_group.gateway.id]
  associate_public_ip_address = true # Gets a public IP

  root_block_device {
    volume_size = 10
  }

  # We inject the caller-worker's private IP so nginx can proxy requests to it.
  user_data = templatefile("${path.module}/../scripts/setup-gateway.sh", {
    caller_ip = aws_instance.caller_worker.private_ip
  })

  tags = {
    Name = "api-gateway"
  }
}

# Optional: Associate an Elastic IP to the Gateway to make the IP static
resource "aws_eip" "gateway" {
  instance = aws_instance.api_gateway.id
  domain   = "vpc"

  tags = {
    Name = "gateway-eip"
  }
}
