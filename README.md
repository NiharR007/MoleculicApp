# Moleculic 🧬

A personal AI assistant powered by your own conversation history. Moleculic lets you chat with your past conversations using advanced RAG (Retrieval-Augmented Generation) technology.

![Platform](https://img.shields.io/badge/platform-macOS-lightgrey)
![Swift](https://img.shields.io/badge/Swift-5.9+-orange)
![Rust](https://img.shields.io/badge/Rust-1.75+-red)

## Overview

Moleculic consists of two main components:
- **MacChatApp**: Native macOS UI built with SwiftUI
- **RustIngester1**: Backend RAG service (Rust + PostgreSQL + llama.cpp)

## Features

- 💬 **Chat Interface**: Clean, modern UI inspired by Claude
- 🔍 **Semantic Search**: Vector-based retrieval across all your conversations
- 🧠 **RAG Pipeline**: Context-aware responses using retrieved segments
- ⚡ **Streaming Responses**: Real-time LLM output
- 📊 **Markdown Support**: Rich text rendering with code syntax highlighting
- 🎨 **Premium Dark Theme**: Carefully crafted design system
- 📁 **Conversation Import**: Import ChatGPT conversations.json

## Prerequisites

### System Requirements
- macOS 13.0+ (Ventura or later)
- Apple Silicon (M1/M2/M3) or Intel Mac
- 8GB RAM minimum (16GB recommended)
- 20GB free disk space (for models)

### Required Software

1. **Homebrew**
   ```bash
   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
   ```

2. **Docker Desktop**
   - Download from [docker.com](https://www.docker.com/products/docker-desktop)
   - Or: `brew install --cask docker`

3. **llama.cpp Server**
   ```bash
   brew install llama.cpp
   ```

4. **Rust** (for backend development)
   ```bash
   curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
   ```

5. **Xcode** (for macOS app development)
   - Install from Mac App Store
   - Or: `xcode-select --install`

## Setup

### 1. Clone the Repository

```bash
git clone <your-repo-url>
cd Moleculic
```

### 2. Download LLM Models

Download the required models to `RustIngester1/models/`:

```bash
cd RustIngester1
mkdir -p models
cd models

# Embedding model (Nomic v2, 768-dim, ~1.5GB)
curl -L -o nomic-embed-text-v2-moe.Q4_K_S.gguf \
  https://huggingface.co/nomic-ai/nomic-embed-text-v1.5-GGUF/resolve/main/nomic-embed-text-v2-moe.Q4_K_S.gguf

# Chat model (Qwen 2.5 3B, ~2GB)
curl -L -o Qwen2.5-3B-Instruct-Q4_K_M.gguf \
  https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf

cd ../..
```

### 3. Setup Backend (RustIngester1)

```bash
cd RustIngester1

# Copy environment template
cp .env.example .env
# Edit .env if needed (defaults should work)

# Start PostgreSQL
docker compose up -d postgres

# Wait for postgres to be ready
sleep 5

# Create database and run migrations
docker exec -it rustingester-postgres psql -U postgres -c "CREATE DATABASE rustingester;"
docker exec -i rustingester-postgres psql -U postgres -d rustingester < migrations/002_digital_twin_schema.sql

# Build and start Rust backend
docker compose build rustingester
docker compose up -d rustingester

# Start LLM servers (embedding + chat)
./start_local_llms.sh
```

Verify services are running:
```bash
curl http://localhost:3000/health  # Backend API
curl http://localhost:8080/health  # Embedding server
curl http://localhost:8081/health  # Chat server
```

### 4. Build macOS App

```bash
cd MacChatApp

# Build the app
./bundle.sh

# The app will launch automatically
# Or run manually:
open Moleculic.app
```

## Usage

### Importing Conversations

1. Export your ChatGPT conversations:
   - Go to ChatGPT Settings → Data Controls → Export Data
   - Download `conversations.json`

2. In Moleculic app:
   - Click Settings (gear icon)
   - Click "Import conversations.json"
   - Select your downloaded file
   - Wait for ingestion to complete

3. Trigger embedding:
   ```bash
   curl -X POST http://localhost:3000/ingest/segments/embed
   ```

### Chatting

- Type your question in the input box
- Press Enter or click Send
- The app will:
  1. Search your conversation history
  2. Find relevant segments
  3. Generate a contextualized response

## Development

### Backend Development

```bash
cd RustIngester1

# Run in development mode
cargo run

# Run tests
cargo test

# View logs
docker logs -f rustingester-service
```

### Frontend Development

```bash
cd MacChatApp

# Build
swift build

# Run
swift run

# For Xcode development
open Package.swift
```

### API Endpoints

**Backend API (port 3000)**
- `GET /health` - Health check
- `POST /ingest/chatgpt` - Ingest conversations
- `POST /ingest/segments/embed` - Batch embed segments
- `POST /api/context/retrieve` - Retrieve context
- `POST /api/chat` - Chat with RAG

**Embedding Server (port 8080)**
- `POST /embedding` - Generate embeddings

**Chat Server (port 8081)**
- `POST /v1/chat/completions` - OpenAI-compatible chat

## Project Structure

```
Moleculic/
├── MacChatApp/              # Swift macOS app
│   ├── Sources/
│   │   ├── App/            # App entry point
│   │   ├── MacChatAppCore/ # Core UI & logic
│   │   ├── Services/       # API services
│   │   └── Views/          # Additional views
│   ├── Package.swift
│   ├── Info.plist
│   └── bundle.sh           # Build script
│
├── RustIngester1/          # Rust backend
│   ├── src/
│   │   ├── api/           # API routes & handlers
│   │   ├── db/            # Database models & ops
│   │   └── etl/           # Embedding logic
│   ├── migrations/        # SQL schema
│   ├── docker-compose.yml
│   └── Cargo.toml
│
├── SVG/                    # Logo assets
├── Outfit/                 # Font files
└── README.md
```

## Troubleshooting

### Services won't start

```bash
# Check Docker
docker ps

# Restart services
cd RustIngester1
docker compose restart

# Check logs
docker logs rustingester-service
docker logs rustingester-postgres
```

### LLM servers not responding

```bash
# Kill existing processes
lsof -ti:8080 | xargs kill -9
lsof -ti:8081 | xargs kill -9

# Restart
cd RustIngester1
./start_local_llms.sh
```

### Database issues

```bash
# Reset database
cd RustIngester1
./reset_db.sh

# Recreate
docker exec -i rustingester-postgres psql -U postgres -d rustingester < migrations/002_digital_twin_schema.sql
```

### App won't build

```bash
# Clean build
cd MacChatApp
rm -rf .build
swift build --clean
./bundle.sh
```

## Architecture

### RAG Pipeline

1. **Ingestion**: ChatGPT conversations → Database segments
2. **Embedding**: Segments → 768-dim vectors (Nomic v2)
3. **Retrieval**: Query → Top-k similar segments (cosine similarity)
4. **Generation**: Context + Query → LLM → Response (Qwen 2.5 3B)

### Tech Stack

- **Frontend**: SwiftUI, MarkdownUI, AppKit
- **Backend**: Axum (Rust), PostgreSQL, pgvector
- **ML**: llama.cpp, Nomic Embed, Qwen 2.5
- **Infrastructure**: Docker, Docker Compose

## Performance

- **Embedding**: ~50 segments/second
- **Retrieval**: <100ms for top-20 results
- **Generation**: ~30 tokens/second (M1 Mac)
- **Memory**: ~4GB total (models + services)

## License

MIT License - See LICENSE file for details

## Contributing

Contributions welcome! Please:
1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Submit a pull request

## Acknowledgments

- [llama.cpp](https://github.com/ggerganov/llama.cpp) - LLM inference
- [Nomic AI](https://www.nomic.ai/) - Embedding models
- [Qwen Team](https://github.com/QwenLM/Qwen) - Chat models
- [MarkdownUI](https://github.com/gonzalezreal/swift-markdown-ui) - Markdown rendering

---

**Built with ❤️ for personal AI assistants**
