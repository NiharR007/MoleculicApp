FROM python:3.12-slim

WORKDIR /app

# Install minimal build/runtime deps
RUN pip install --no-cache-dir --upgrade pip

# Copy and install requirements
COPY tui/requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r /app/requirements.txt

# Copy app code
COPY tui/ /app/tui/

# Default envs (can be overridden by compose)
ENV LLAMA_BASE_URL=http://llama-chat:8081 \
    LLAMA_MODEL=Qwen2.5-3B-Instruct \
    PYTHONUNBUFFERED=1

# Run the Textual app
ENTRYPOINT ["python", "-m", "tui"]
