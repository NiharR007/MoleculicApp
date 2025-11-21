import json
import httpx
from . import config as cfg


class LlamaCppClient:
    def __init__(self, base_url: str | None = None, model: str | None = None, temperature: float | None = None, max_tokens: int | None = None) -> None:
        self.base_url = base_url or cfg.LLAMA_BASE_URL
        self.model = model or cfg.LLAMA_MODEL
        self.temperature = cfg.LLAMA_TEMPERATURE if temperature is None else temperature
        self.max_tokens = cfg.LLAMA_MAX_TOKENS if max_tokens is None else max_tokens

    async def astream_chat(self, messages):
        url = f"{self.base_url}/v1/chat/completions"
        payload = {
            "model": self.model,
            "messages": messages,
            "temperature": self.temperature,
            "max_tokens": self.max_tokens,
            "stream": True,
        }
        timeout = httpx.Timeout(60.0, read=None)
        async with httpx.AsyncClient(timeout=timeout) as client:
            async with client.stream("POST", url, json=payload) as resp:
                resp.raise_for_status()
                async for line in resp.aiter_lines():
                    if not line:
                        continue
                    if not line.startswith("data: "):
                        continue
                    data = line[6:].strip()
                    if data == "[DONE]":
                        break
                    try:
                        obj = json.loads(data)
                    except Exception:
                        continue
                    choices = obj.get("choices") or []
                    if not choices:
                        continue
                    choice = choices[0]
                    # Support multiple streaming shapes
                    content = None
                    delta = choice.get("delta") or {}
                    if isinstance(delta, dict):
                        content = delta.get("content")
                    if not content:
                        content = choice.get("text")  # some servers use text
                    if not content:
                        # fallback: if server streams full message in message.content
                        content = (choice.get("message") or {}).get("content")
                    if content:
                        yield content

    async def achat(self, messages) -> str:
        url = f"{self.base_url}/v1/chat/completions"
        payload = {
            "model": self.model,
            "messages": messages,
            "temperature": self.temperature,
            "max_tokens": self.max_tokens,
            "stream": False,
        }
        async with httpx.AsyncClient(timeout=60.0) as client:
            r = await client.post(url, json=payload)
            r.raise_for_status()
            data = r.json()
            choices = data.get("choices") or []
            if not choices:
                return ""
            choice = choices[0]
            # Support both chat and completion shapes
            msg = choice.get("message") or {}
            content = msg.get("content") if isinstance(msg, dict) else None
            if not content:
                content = choice.get("text", "")
            return content or ""
