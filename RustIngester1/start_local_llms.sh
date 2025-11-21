#!/bin/bash

# Kill existing processes on ports 8080 and 8081 if any
lsof -ti:8080 | xargs kill -9 2>/dev/null
lsof -ti:8081 | xargs kill -9 2>/dev/null

echo "Starting Embedding Server (port 8080)..."
/opt/homebrew/bin/llama-server \
  -m ./models/nomic-embed-text-v2-moe.Q4_K_S.gguf \
  --port 8080 \
  --embeddings \
  -c 8192 \
  -ub 2048 \
  --host 0.0.0.0 \
  --n-gpu-layers 99 \
  > embedding_server.log 2>&1 &

echo "Starting Chat Server (port 8081)..."
/opt/homebrew/bin/llama-server \
  -m ./models/Qwen2.5-3B-Instruct-Q4_K_M.gguf \
  --port 8081 \
  --host 0.0.0.0 \
  --alias Qwen2.5-3B-Instruct \
  -c 8192 \
  --n-gpu-layers 99 \
  > chat_server.log 2>&1 &

echo "Servers started in background. Logs: embedding_server.log, chat_server.log"
