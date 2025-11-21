import os
from dotenv import load_dotenv

# Load environment variables from a .env file if present
load_dotenv()

LLAMA_BASE_URL = os.environ.get("LLAMA_BASE_URL", "http://127.0.0.1:8081")
LLAMA_MODEL = os.environ.get("LLAMA_MODEL", "Gemma-3-1B-Instruct")
LLAMA_TEMPERATURE = float(os.environ.get("LLAMA_TEMPERATURE", "0.4"))  # Slightly more creative for detailed responses
LLAMA_MAX_TOKENS = int(os.environ.get("LLAMA_MAX_TOKENS", "1536"))  # Increased for more detailed, comprehensive answers
SYSTEM_PROMPT = os.environ.get("SYSTEM_PROMPT", "You are a helpful coding assistant. Be concise and accurate.")
INGESTER_API_URL = os.environ.get("INGESTER_API_URL", "http://127.0.0.1:3000")
