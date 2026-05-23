#!/bin/bash
# Startup script for Python Inference Worker VM (Debian)
# This worker registers with the remote engine on the TypeScript VM

set -e
exec > /var/log/startup.log 2>&1
echo "Starting Python inference worker setup..."

# 1. Inject Caller Worker private IP (Server host)
CALLER_IP="${caller_ip}"
echo "Central iii engine is running on: $CALLER_IP"

# 2. Update package list and install dependencies
apt-get update -y
apt-get install -y python3 python3-pip python3-venv git curl build-essential

# 3. Clone the hiring repository
mkdir -p /opt/inference-worker
cd /opt/inference-worker
git clone https://github.com/Alchemyst-ai/hiring.git .

# 4. Navigate to the nested worker directory
cd /opt/inference-worker/may-2026/devops/quickstart/workers/inference-worker

# Overwrite inference_worker.py with the optimized CPU-based non-blocking worker script
cat > inference_worker.py << 'EOF'
import os
import asyncio
import logging
from typing import Any, Dict, List
from transformers import AutoModelForCausalLM, AutoTokenizer
from iii import InitOptions, Logger, register_worker

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s"
)
logger = logging.getLogger("inference_worker")

MODEL_ID = "ggml-org/gemma-3-270m-GGUF"
GGUF_FILE = "gemma-3-270m-Q8_0.gguf"

logger.info("Loading tokenizer and model (local files)...")
tokenizer = AutoTokenizer.from_pretrained(MODEL_ID, gguf_file=GGUF_FILE, local_files_only=False)
model = AutoModelForCausalLM.from_pretrained(MODEL_ID, gguf_file=GGUF_FILE, local_files_only=False)
logger.info("Model loaded successfully.")

# Custom chat template from the assignment template
tokenizer.chat_template = ("""{{ bos_token }}
{%- if messages[0]['role'] == 'system' -%}
    {%- if messages[0]['content'] is string -%}
        {%- set first_user_prefix = messages[0]['content'] + '\n\n' -%}
    {%- else -%}
        {%- set first_user_prefix = messages[0]['content'][0]['text'] + '\n\n' -%}
    {%- endif -%}
    {%- set loop_messages = messages[1:] -%}
{%- else -%}
    {%- set first_user_prefix = "" -%}
    {%- set loop_messages = messages -%}
{%- endif -%}
{%- for message in loop_messages -%}
    {%- if (message['role'] == 'user') != (loop.index0 % 2 == 0) -%}
        {{ raise_exception("Conversation roles must alternate user/assistant/user/assistant/...") }}
    {%- endif -%}
    {%- if (message['role'] == 'assistant') -%}
        {%- set role = "model" -%}
    {%- else -%}
        {%- set role = message['role'] -%}
    {%- endif -%}
    {{ '<start_of_turn>' + role + '\n' + (first_user_prefix if loop.first else "") }}
    {%- if message['content'] is string -%}
        {{ message['content'] | trim }}
    {%- elif message['content'] is iterable -%}
        {%- for item in message['content'] -%}
            {%- if item['type'] == 'image' -%}
                {{ '📷' }}
            {%- elif item['type'] == 'text' -%}
                {{ item['text'] | trim }}
            {%- endif -%}
        {%- endfor -%}
    {%- else -%}
        {{ raise_exception("Invalid content type") }}
    {%- endif -%}
    {{ '<end_of_turn>\n' }}
{%- endfor -%}
{%- if add_generation_prompt -%}
    {{'<start_of_turn>model\n'}}
{%- endif -%}""")

def execute_cpu_inference(messages: List[Dict[str, Any]]) -> str:
    """Executes model generation on the CPU with repetition constraints."""
    text = tokenizer.apply_chat_template(messages, tokenize=False, add_generation_prompt=True)
    inputs = tokenizer(text, return_tensors="pt").to(model.device)

    outputs = model.generate(
        **inputs,
        max_new_tokens=256,
        eos_token_id=[1, 106],
        do_sample=True,
        temperature=0.3,
        top_p=0.9,
        repetition_penalty=1.2,
    )
    return tokenizer.decode(outputs[0][inputs["input_ids"].shape[-1]:], skip_special_tokens=True)

async def run_inference_handler(payload: Dict[str, Any]) -> Dict[str, Any]:
    """Async wrapper that offloads blocking inference to a thread pool."""
    logger.info("Processing inference request.")
    messages = payload.get("messages", [])
    
    result = await asyncio.to_thread(execute_cpu_inference, messages)
    
    logger.info("Inference generation completed.")
    return {"choices": [{"message": {"role": "assistant", "content": result}}]}

def main():
    engine_url = os.environ.get("III_URL", "ws://localhost:49134")
    logger.info(f"Connecting to engine at {engine_url}...")
    
    iii = register_worker(
        engine_url,
        InitOptions(worker_name="math-worker"),
    )

    iii.register_function("inference::run_inference", run_inference_handler)
    logger.info("Inference worker connected and listening for calls.")

    try:
        while True:
            import time
            time.sleep(1)
    except KeyboardInterrupt:
        logger.info("Shutting down inference worker...")

if __name__ == "__main__":
    main()
EOF

# 5. Set up virtual environment and install pip dependencies
python3 -m venv venv
source venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt

# 6. Create a systemd service to run the standalone worker script
cat > /etc/systemd/system/inference-worker.service << EOF
[Unit]
Description=Python Inference Worker (Gemma Model)
After=network.target
StartLimitIntervalSec=0

[Service]
Type=simple
User=root
WorkingDirectory=/opt/inference-worker/may-2026/devops/quickstart/workers/inference-worker
ExecStart=/opt/inference-worker/may-2026/devops/quickstart/workers/inference-worker/venv/bin/python /opt/inference-worker/may-2026/devops/quickstart/workers/inference-worker/inference_worker.py
Restart=always
RestartSec=15
Environment=HOME=/root
Environment=HF_HOME=/opt/models
Environment=III_URL=ws://$CALLER_IP:49134

[Install]
WantedBy=multi-user.target
EOF

# 7. Start and enable the service
systemctl daemon-reload
systemctl enable inference-worker
systemctl start inference-worker

echo "Inference worker setup completed successfully!"
