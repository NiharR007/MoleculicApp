# Moleculic TUI

Terminal User Interface for querying the RustIngester knowledge graph and similarity search.

## Features

- **Interactive Query Interface**: Ask questions and get context-aware responses
- **Multiple Retrieval Modes**: Toggle between `direct_only` and `hybrid` retrieval
- **Knowledge Graph Integration**: Access knowledge graph edges and evidence messages
- **LLM-Powered Answers**: Local LLM generates answers based on retrieved context
- **Similarity Search**: Find similar knowledge graph edges
- **Async Task Management**: Cancel ongoing queries with Ctrl+D

## Prerequisites

1. **RustIngester Service**: Must be running (default: `http://127.0.0.1:3000`)
2. **Llama.cpp Server**: Must be running with a model loaded (default: `http://127.0.0.1:8081`)
3. **Python 3.10+**: Required for type annotation syntax

## Installation

```bash
cd tui
pip install -r requirements.txt
```

## Configuration

Copy `.env.example` to `.env` and adjust values:

```bash
cp .env.example .env
```

Edit `.env` to configure:
- `INGESTER_API_URL`: RustIngester API endpoint
- `LLAMA_BASE_URL`: Llama.cpp server endpoint
- `LLAMA_MODEL`: Model name
- `LLAMA_TEMPERATURE`: Generation temperature
- `LLAMA_MAX_TOKENS`: Max tokens per response

## Usage

### Running the TUI

```bash
python -m tui
```

Or directly:

```bash
python tui/app.py
```

### Keyboard Shortcuts

| Shortcut | Action | Description |
|----------|--------|-------------|
| **Ctrl+C** | Quit | Exit the application |
| **Ctrl+D** | Cancel | Stop ongoing query/generation |
| **Ctrl+L** | Clear | Clear the chat log |
| **Ctrl+T** | Toggle Mode | Switch between Direct Only and Hybrid retrieval |

### Retrieval Modes

- **Direct Only**: Retrieves messages directly based on vector similarity
- **Hybrid**: Combines direct retrieval with knowledge graph traversal

The current mode is displayed in the subtitle. Press **Ctrl+T** to toggle.

## Query Flow

When you submit a query:

1. **Context Retrieval**: Fetches relevant context from RustIngester `/query/llm-context`
2. **Message Details**: Retrieves full message content via `/query/messages`
3. **LLM Answer**: Local LLM generates an answer using the context
4. **Similarity Search**: Finds similar knowledge graph edges via `/query/similar`

## Troubleshooting

### "Cannot connect" Error

- Check if RustIngester is running: `curl http://127.0.0.1:3000/health`
- Check if Llama.cpp is running: `curl http://127.0.0.1:8081/health`
- Verify URLs in `.env` match your service endpoints

### Timeout Errors

- Increase timeout values in `ingester_client.py`
- Check network connectivity
- Ensure services aren't overloaded

### Empty Responses

- Verify data exists in the database
- Check RustIngester logs for errors
- Try different queries or retrieval modes

## Customization

### System Prompt

Edit `prompt.txt` to customize the LLM's behavior and instructions.

### Styling

Modify the CSS in `app.py` (line 51-57) to customize the TUI appearance.

### Retrieval Parameters

Edit `app.py` line 205-211 to adjust:
- `top_k`: Number of results to retrieve
- `max_tokens`: Token limit for context
- `include_kg_edges`: Whether to include KG edges

## Development

### File Structure

```
tui/
├── __init__.py           # Package init
├── __main__.py           # Entry point
├── app.py                # Main TUI application
├── config.py             # Configuration loader
├── ingester_client.py    # RustIngester API client
├── llama_client.py       # Llama.cpp client
├── prompt.txt            # System prompt
├── requirements.txt      # Python dependencies
├── .env.example          # Environment template
└── README.md             # This file
```

### Adding New Features

1. **New API Endpoint**: Add function to `ingester_client.py`
2. **New Action**: Add binding and action method to `ChatApp` in `app.py`
3. **UI Component**: Modify `compose()` and CSS in `app.py`

## License

See parent project license.
