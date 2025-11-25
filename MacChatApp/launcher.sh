#!/bin/bash

# Moleculic Launcher Script
# Handles service startup (Docker + Native Binaries) and app launch

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
RESOURCES_DIR="$DIR/../Resources"
DOCKER_DIR="$RESOURCES_DIR/docker"
BINARIES_DIR="$RESOURCES_DIR/binaries"
MODELS_DIR="$RESOURCES_DIR/models"
MODELS_DIR="$RESOURCES_DIR/models"
# Use Application Support for mutable data
DATA_DIR="$HOME/Library/Application Support/Moleculic/Data"
mkdir -p "$DATA_DIR"
LOG_DIR="$HOME/.moleculic/logs"

mkdir -p "$LOG_DIR"

# Function to check if Docker is running
check_docker() {
    # 1. Check if Docker binary exists
    if ! command -v docker &> /dev/null; then
        echo "Docker binary not found."
        export MOLECULIC_DOCKER_MISSING=1
        return
    fi

    # 2. Check if Docker daemon is running
    if ! docker info > /dev/null 2>&1; then
        echo "Docker is not running. Attempting to start Docker Desktop..."
        
        # Try to open Docker Desktop
        if [ -d "/Applications/Docker.app" ]; then
            open -a Docker
        else
            echo "Docker app not found in /Applications"
            export MOLECULIC_DOCKER_NOT_RUNNING=1
            return
        fi

        # Wait for Docker to start (up to 60 seconds)
        local retries=0
        while [ $retries -lt 30 ]; do
            if docker info > /dev/null 2>&1; then
                echo "Docker started successfully."
                return
            fi
            echo "Waiting for Docker to start... ($retries/30)"
            sleep 2
            ((retries++))
        done

        echo "Timed out waiting for Docker to start."
        export MOLECULIC_DOCKER_NOT_RUNNING=1
        return
    fi
}

# Function to start services
start_services() {
    echo "Starting Moleculic services..."
    
    # 1. Start Postgres (Docker)
    # We use the docker-compose.yml bundled in Resources/docker
    cd "$DOCKER_DIR"
    docker compose up -d postgres
    if [ $? -ne 0 ]; then
        # Try to see if it's already running or if we can ignore
        echo "Docker compose failed, checking if postgres is running..."
        if ! docker ps | grep -q postgres; then
             osascript -e 'display alert "Service Startup Failed" message "Failed to start database. Please check Docker status."'
             exit 1
        fi
    fi

    # 2. Start Embeddings Server (Native)
    echo "Starting Embeddings Server..."
    "$BINARIES_DIR/llama-server" \
      -m "$MODELS_DIR/nomic-embed-text-v2-moe.Q4_K_S.gguf" \
      --port 8080 \
      --embeddings \
      -c 8192 \
      -ub 2048 \
      --host 0.0.0.0 \
      --n-gpu-layers 99 \
      > "$LOG_DIR/embedding_server.log" 2>&1 &
    EMBED_PID=$!
    echo $EMBED_PID > "$LOG_DIR/embed.pid"

    # 3. Start Chat Server (Native)
    echo "Starting Chat Server..."
    "$BINARIES_DIR/llama-server" \
      -m "$MODELS_DIR/Qwen2.5-3B-Instruct-Q4_K_M.gguf" \
      --port 8081 \
      --host 0.0.0.0 \
      --alias Qwen2.5-3B-Instruct \
      -c 8192 \
      --n-gpu-layers 99 \
      > "$LOG_DIR/chat_server.log" 2>&1 &
    CHAT_PID=$!
    echo $CHAT_PID > "$LOG_DIR/chat.pid"

    # 4. Start Rust Backend (Native)
    echo "Starting Rust Backend..."
    # Set environment variables for Rust backend
    export DATABASE_URL="postgresql://postgres:postgres@localhost:5432/rustingester"
    export EMBED_SERVER_URL="http://localhost:8080"
    export LSH_BUCKETS=8
    export SERVER_PORT=3000
    export RUST_LOG=info
    export CONVERSATIONS_PATH="$DATA_DIR/conversations.json"

    "$BINARIES_DIR/rustingester" > "$LOG_DIR/rustingester.log" 2>&1 &
    RUST_PID=$!
    echo $RUST_PID > "$LOG_DIR/rust.pid"
}

# Function to stop services
cleanup() {
    echo "Stopping Moleculic services..."
    
    # Kill native processes
    if [ -f "$LOG_DIR/embed.pid" ]; then
        kill $(cat "$LOG_DIR/embed.pid") 2>/dev/null
        rm "$LOG_DIR/embed.pid"
    fi
    if [ -f "$LOG_DIR/chat.pid" ]; then
        kill $(cat "$LOG_DIR/chat.pid") 2>/dev/null
        rm "$LOG_DIR/chat.pid"
    fi
    if [ -f "$LOG_DIR/rust.pid" ]; then
        kill $(cat "$LOG_DIR/rust.pid") 2>/dev/null
        rm "$LOG_DIR/rust.pid"
    fi

    # Stop Docker (Optional: might want to keep DB running for speed)
    # cd "$DOCKER_DIR"
    # docker compose stop
}

# Main execution
check_docker

if [ -z "$MOLECULIC_DOCKER_MISSING" ] && [ -z "$MOLECULIC_DOCKER_NOT_RUNNING" ]; then
    start_services
fi

# Launch the actual Mac App executable
# The actual binary is renamed to MacChatAppBin in bundle.sh
export MOLECULIC_DOCKER_MISSING
export MOLECULIC_DOCKER_NOT_RUNNING
"$DIR/MacChatAppBin"

# Cleanup when app exits
cleanup
