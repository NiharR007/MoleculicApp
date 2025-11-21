import httpx
from typing import Any, Dict, List, Optional
from .config import INGESTER_API_URL


async def check_service_health(timeout_s: float = 5.0) -> tuple[bool, str]:
    """
    Check if RustIngester service is available.
    Returns (is_available, message).
    """
    try:
        url = f"{INGESTER_API_URL}/health"
        async with httpx.AsyncClient(timeout=timeout_s) as client:
            r = await client.get(url)
            if r.status_code == 200:
                return (True, "Service is available")
            else:
                return (False, f"Service returned status {r.status_code}")
    except httpx.ConnectError:
        return (False, f"Cannot connect to {INGESTER_API_URL}")
    except httpx.TimeoutException:
        return (False, f"Connection timeout to {INGESTER_API_URL}")
    except Exception as e:
        return (False, f"Error: {e}")


async def fetch_llm_context(
    query: str,
    *,
    top_k: int = 10,
    max_tokens: int = 1500,
    include_kg_edges: bool = False,
    retrieval_mode: str = "direct_only",
    timeout_s: float = 30.0,
) -> Optional[Dict[str, Any]]:
    """
    Call RustIngester's /query/llm-context endpoint to retrieve formatted context.
    Returns None on failure.
    Expected response shape:
      {
        "formatted_context": {
           "messages": [{"role": str, "content": str, ...}],
           "total_tokens_estimate": int,
           "context_window_used": float,
           "unique_conversations": int
        },
        "knowledge_graph_edges": [...],
        "query_duration_ms": int,
        "total_evidence_messages": int
      }
    """
    url = f"{INGESTER_API_URL}/query/llm-context"
    payload = {
        "query": query,
        "top_k": top_k,
        "max_tokens": max_tokens,
        "include_kg_edges": include_kg_edges,
        "retrieval_mode": retrieval_mode,
    }
    try:
        async with httpx.AsyncClient(timeout=timeout_s) as client:
            r = await client.post(url, json=payload)
            r.raise_for_status()
            data = r.json()
            return data
    except httpx.ConnectError as e:
        print(f"[ERROR] Cannot connect to {url}: {e}")
        return None
    except httpx.TimeoutException as e:
        print(f"[ERROR] Timeout connecting to {url}: {e}")
        return None
    except Exception as e:
        print(f"[ERROR] Failed to fetch LLM context: {e}")
        return None


async def query_similar(
    query: str,
    *,
    top_k: Optional[int] = None,
    threshold: Optional[float] = None,
    timeout_s: float = 20.0,
) -> Optional[Dict[str, Any]]:
    """Call /query/similar for similarity scores on KG edges.
    Returns response JSON on success or None on error.
    Response shape (from api/models.rs):
      { "results": [
          {"session_id": str,
           "edge": {"source": str, "relation": str, "target": str},
           "similarity": float,
           "distance": float,
           "evidence_message_ids": [str]
          }
        ],
        "count": int
      }
    """
    url = f"{INGESTER_API_URL}/query/similar"
    payload: Dict[str, Any] = {"query": query}
    if top_k is not None:
        payload["top_k"] = top_k
    if threshold is not None:
        payload["threshold"] = threshold
    try:
        async with httpx.AsyncClient(timeout=timeout_s) as client:
            r = await client.post(url, json=payload)
            r.raise_for_status()
            return r.json()
    except httpx.ConnectError as e:
        print(f"[ERROR] Cannot connect to {url}: {e}")
        return None
    except httpx.TimeoutException as e:
        print(f"[ERROR] Timeout connecting to {url}: {e}")
        return None
    except Exception as e:
        print(f"[ERROR] Failed to query similar: {e}")
        return None


def summarize_similarity(resp: Dict[str, Any], query: str) -> str:
    """Deterministically summarize similarity results into English.
    Produces a short paragraph plus a ranked list.
    """
    results: List[Dict[str, Any]] = list(resp.get("results") or [])
    if not results:
        return "No similar knowledge found."

    # Top match
    top = results[0]
    edge = top.get("edge") or {}
    top_line = (
        f"Top match: {edge.get('source','?')} {edge.get('relation','?')} {edge.get('target','?')} "
        f"(sim={top.get('similarity',0):.3f})"
    )

    # Relation frequencies for a hint
    from collections import Counter
    rels = Counter((r.get("edge") or {}).get("relation") for r in results if (r.get("edge") or {}).get("relation"))
    rel_hint = ", ".join(f"{k}×{v}" for k, v in rels.most_common(3)) if rels else "n/a"

    lines = [
        f"I searched the knowledge graph for: '{query}'.",
        top_line,
        f"Common relations: {rel_hint}.",
        "",
        "Top results:",
    ]
    for i, r in enumerate(results, 1):
        e = r.get("edge") or {}
        msg_count = len(r.get("evidence_message_ids") or [])
        lines.append(
            f" {i}. {e.get('source','?')} {e.get('relation','?')} {e.get('target','?')} "
            f"(sim={r.get('similarity',0):.3f}, evidence_msgs={msg_count})"
        )

    return "\n".join(lines)


def summarize_llm_context(resp: Dict[str, Any]) -> str:
    fc = resp.get("formatted_context") or {}
    messages: List[Dict[str, Any]] = list(fc.get("messages") or [])
    total_tokens = fc.get("total_tokens_estimate") or 0
    used_pct = fc.get("context_window_used") or 0
    uniq_convos = fc.get("unique_conversations") or 0

    header = (
        f"LLM context: {len(messages)} messages, tokens≈{total_tokens}, "
        f"window used={used_pct:.1f}%, unique conversations={uniq_convos}"
    )
    if not messages:
        return header

    lines: List[str] = [header, "", "Top context messages:"]
    for i, m in enumerate(messages[:5], 1):
        role = (m.get("role") or "user").strip()
        content = (m.get("content") or "").replace("\n", " ")
        content = content[:240] + ("…" if len(content) > 240 else "")
        mid = str(m.get("message_id") or "?")
        score = m.get("relevance_score")
        score_s = f", score={score:.3f}" if isinstance(score, (int, float)) else ""
        lines.append(f" {i}. [{role}] {content} (id={mid}{score_s})")
    return "\n".join(lines)


async def fetch_messages_by_ids(
    message_ids: List[str], *, timeout_s: float = 20.0
) -> Optional[Dict[str, Any]]:
    url = f"{INGESTER_API_URL}/query/messages"
    payload: Dict[str, Any] = {"message_ids": message_ids}
    try:
        async with httpx.AsyncClient(timeout=timeout_s) as client:
            r = await client.post(url, json=payload)
            r.raise_for_status()
            return r.json()
    except httpx.ConnectError as e:
        print(f"[ERROR] Cannot connect to {url}: {e}")
        return None
    except httpx.TimeoutException as e:
        print(f"[ERROR] Timeout connecting to {url}: {e}")
        return None
    except Exception as e:
        print(f"[ERROR] Failed to fetch messages: {e}")
        return None
