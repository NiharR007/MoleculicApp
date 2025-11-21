#!/usr/bin/env python3
"""
Build a structural conversation graph in Apache AGE from conversations.json.

What it creates (no LLM required):
- (:Conversation {id})
- (:Author {name})  e.g., "user", "assistant"
- (:Message {id, role, conv_id, ts, content})  content truncated via --content-chars
- (:Conversation)-[:HAS_MESSAGE]->(:Message)
- (:Message)-[:FOLLOWS]->(:Message)      (within a conversation)
- (:Author)-[:AUTHORED]->(:Message)
- Optional: (:Message)-[:MENTIONS]->(:Term {value}) via simple keyword extraction (--do-terms)

Usage examples:
  python scripts/build_age_graph.py --input Data/conversations.json --db-url postgresql://postgres:postgres@localhost:5432/rustingester --graph-name sem_graph
  
Windows CMD quoting example (db URL with special chars):
  python scripts\build_age_graph.py --input Data\conversations.json --db-url "postgresql://postgres:postgres@localhost:5432/rustingester" --graph-name sem_graph

Docker (via compose) example:
  docker compose --profile etl up graph-builder

Requires:
  pip install -r scripts/requirements.txt

Notes:
- This uses MERGE to avoid duplicates and batches work via UNWIND.
- No dependency on GraphRAG or any LLM pipeline.
- For large datasets, adjust --chunk-size.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import uuid
from typing import Any, Dict, Iterable, List, Optional

try:
    import psycopg2
    import psycopg2.extras
except Exception as e:  # pragma: no cover
    print("Error: psycopg2 is required. Run: pip install -r scripts/requirements.txt", file=sys.stderr)
    raise


# -------------------------
# Parsing conversations
# -------------------------

def _first_non_empty(d: Dict[str, Any], keys: List[str], default: Any = None) -> Any:
    for k in keys:
        if k in d and d[k] not in (None, ""):
            return d[k]
    return default


def load_conversations(path: str) -> List[Dict[str, Any]]:
    """
    Load conversations in a flexible way.
    Returns a normalized list:
    [
      {
        "conversation_id": str,
        "messages": [
           {"id": str, "role": str, "content": str, "timestamp": Optional[str]}
        ]
      }, ...
    ]
    """
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)

    # Case: dict with a key holding list of conversations
    if isinstance(data, dict):
        for key in ("conversations", "sessions", "dialogs", "data"):
            if key in data and isinstance(data[key], list):
                data = data[key]
                break

    if isinstance(data, list):
        # list of conversations OR list of messages (with conversation_id)
        if data and isinstance(data[0], dict) and ("messages" in data[0] or "turns" in data[0]):
            # Already in conversation form
            result: List[Dict[str, Any]] = []
            for conv in data:
                conv_id = _first_non_empty(conv, ["conversation_id", "id", "conv_id"], str(uuid.uuid4()))
                messages = conv.get("messages") or conv.get("turns") or []
                norm_msgs: List[Dict[str, Any]] = []
                for i, m in enumerate(messages):
                    mid = _first_non_empty(m, ["id", "message_id", "mid"], f"{conv_id}:{i}")
                    role = (_first_non_empty(m, ["role", "author", "sender", "speaker"], "user") or "user").lower()
                    content = _first_non_empty(m, ["content", "text", "body"], "")
                    ts = _first_non_empty(m, ["timestamp", "created_at", "time"], None)
                    norm_msgs.append({"id": str(mid), "role": role, "content": content or "", "timestamp": ts})
                result.append({"conversation_id": str(conv_id), "messages": norm_msgs})
            return result
        else:
            # Maybe a flat list of messages with conversation_id
            by_conv: Dict[str, List[Dict[str, Any]]] = {}
            for i, m in enumerate(data):
                if not isinstance(m, dict):
                    continue
                conv_id = _first_non_empty(m, ["conversation_id", "conv_id"], None)
                if not conv_id:
                    # Put in a synthetic conversation
                    conv_id = "conv:" + str(uuid.uuid4())
                mid = _first_non_empty(m, ["id", "message_id", "mid"], f"{conv_id}:{i}")
                role = (_first_non_empty(m, ["role", "author", "sender", "speaker"], "user") or "user").lower()
                content = _first_non_empty(m, ["content", "text", "body"], "")
                ts = _first_non_empty(m, ["timestamp", "created_at", "time"], None)
                by_conv.setdefault(str(conv_id), []).append({
                    "id": str(mid), "role": role, "content": content or "", "timestamp": ts
                })
            return [{"conversation_id": cid, "messages": msgs} for cid, msgs in by_conv.items()]

    raise ValueError("Unsupported conversations.json structure")


# -------------------------
# Simple term extraction (optional)
# -------------------------
_STOPWORDS = set(
    """
    a an the and or but if then else when while to from of for in on at by with as is are was were be been being this that these those you your yours me my we our ours they their them it its i he she him her us about into not no yes do does did done just can could should would will may might up down out over under here there one two three four five six seven eight nine ten ok thanks thank hi hello hey please
    """.split()
)

TOKEN_RE = re.compile(r"[A-Za-z0-9_\.\-\+\/#]+")


def extract_terms(text: str, min_len: int = 3, max_len: int = 32, max_terms: int = 12) -> List[str]:
    if not text:
        return []
    tokens = TOKEN_RE.findall(text)
    terms: List[str] = []
    seen = set()
    for tok in tokens:
        t = tok.strip().lower()
        if len(t) < min_len or len(t) > max_len:
            continue
        if t in _STOPWORDS:
            continue
        if t in seen:
            continue
        seen.add(t)
        terms.append(t)
        if len(terms) >= max_terms:
            break
    return terms


# -------------------------
# AGE / Postgres helpers
# -------------------------

def connect_db(db_url: Optional[str], host: Optional[str], port: Optional[int], user: Optional[str], password: Optional[str], database: Optional[str]):
    if db_url:
        conn = psycopg2.connect(db_url)
    else:
        conn = psycopg2.connect(
            host=host or os.getenv("PGHOST", "localhost"),
            port=port or int(os.getenv("PGPORT", "5432")),
            user=user or os.getenv("PGUSER", "postgres"),
            password=password or os.getenv("PGPASSWORD", "postgres"),
            dbname=database or os.getenv("PGDATABASE", "rustingester"),
        )
    conn.autocommit = True
    return conn


def ensure_age_and_graph(cur, graph_name: str, drop_graph: bool = False):
    # Ensure AGE extension is available (ignore errors gracefully on LOAD)
    cur.execute("CREATE EXTENSION IF NOT EXISTS age;")
    try:
        cur.execute("LOAD 'age';")
    except Exception:
        pass  # non-fatal

    if drop_graph:
        try:
            cur.execute("SELECT drop_graph(%s, true);", (graph_name,))
        except Exception:
            pass

    cur.execute("SELECT 1 FROM ag_catalog.ag_graph WHERE name = %s;", (graph_name,))
    exists = cur.fetchone() is not None
    if not exists:
        cur.execute("SELECT create_graph(%s);", (graph_name,))


def run_cypher(cur, graph_name: str, query: str, params: Optional[Dict[str, Any]] = None):
    if params is None:
        params = {}
    # AGE requires explicit casts: graph name::name, query::cstring, params::ag_catalog.agtype
    payload = json.dumps(params)
    cur.execute(
        "SELECT * FROM ag_catalog.cypher(%s::name, %s::cstring, %s::ag_catalog.agtype) AS (v ag_catalog.agtype);",
        (graph_name, query, payload),
    )


def batched(iterable: Iterable[Dict[str, Any]], size: int) -> Iterable[List[Dict[str, Any]]]:
    batch: List[Dict[str, Any]] = []
    for item in iterable:
        batch.append(item)
        if len(batch) >= size:
            yield batch
            batch = []
    if batch:
        yield batch


# -------------------------
# Graph building
# -------------------------

def build_graph(
    conn,
    graph_name: str,
    conversations: List[Dict[str, Any]],
    chunk_size: int = 500,
    do_terms: bool = False,
    content_chars: int = 400,
):
    cur = conn.cursor()

    # Prepare rows
    conv_rows: List[Dict[str, Any]] = []
    author_set: set = set()
    msg_rows: List[Dict[str, Any]] = []
    has_msg_rows: List[Dict[str, Any]] = []
    follows_rows: List[Dict[str, Any]] = []
    authored_rows: List[Dict[str, Any]] = []
    mention_rows: List[Dict[str, Any]] = []  # [{id, terms: [..]}]

    for conv in conversations:
        conv_id = str(conv.get("conversation_id") or uuid.uuid4())
        conv_rows.append({"id": conv_id})
        messages: List[Dict[str, Any]] = conv.get("messages", [])
        prev_id: Optional[str] = None
        for m in messages:
            mid = str(m.get("id") or f"{conv_id}:{uuid.uuid4()}")
            role = str((m.get("role") or "user").lower())
            content = (m.get("content") or "").strip()
            ts = m.get("timestamp")

            author_set.add(role)
            msg_rows.append({
                "id": mid,
                "role": role,
                "conv_id": conv_id,
                "ts": str(ts) if ts is not None else None,
                "content": content[:content_chars],
            })
            has_msg_rows.append({"conv_id": conv_id, "id": mid})
            authored_rows.append({"name": role, "id": mid})

            if prev_id is not None:
                follows_rows.append({"prev_id": prev_id, "id": mid})
            prev_id = mid

            if do_terms:
                terms = extract_terms(content)
                if terms:
                    mention_rows.append({"id": mid, "terms": terms})

    author_rows = [{"name": a} for a in sorted(author_set)]

    # Cypher queries
    q_conv = """
    UNWIND $rows AS row
    MERGE (c:Conversation {id: row.id})
    RETURN 1
    """

    q_author = """
    UNWIND $rows AS row
    MERGE (a:Author {name: row.name})
    RETURN 1
    """

    q_msg = """
    UNWIND $rows AS row
    MERGE (m:Message {id: row.id})
    SET m.role = row.role,
        m.conv_id = row.conv_id,
        m.ts = row.ts,
        m.content = row.content
    RETURN 1
    """

    q_has_msg = """
    UNWIND $rows AS row
    MATCH (c:Conversation {id: row.conv_id}), (m:Message {id: row.id})
    MERGE (c)-[:HAS_MESSAGE]->(m)
    RETURN 1
    """

    q_authored = """
    UNWIND $rows AS row
    MATCH (a:Author {name: row.name}), (m:Message {id: row.id})
    MERGE (a)-[:AUTHORED]->(m)
    RETURN 1
    """

    q_follows = """
    UNWIND $rows AS row
    MATCH (p:Message {id: row.prev_id}), (n:Message {id: row.id})
    MERGE (p)-[:FOLLOWS]->(n)
    RETURN 1
    """

    q_mentions = """
    UNWIND $rows AS row
      UNWIND row.terms AS term
        MERGE (t:Term {value: term})
        WITH row, t
        MATCH (m:Message {id: row.id})
        MERGE (m)-[:MENTIONS]->(t)
    RETURN 1
    """

    # Execute in batches
    for rows in batched(conv_rows, chunk_size):
        run_cypher(cur, graph_name, q_conv, {"rows": rows})
    if author_rows:
        for rows in batched(author_rows, chunk_size):
            run_cypher(cur, graph_name, q_author, {"rows": rows})
    for rows in batched(msg_rows, chunk_size):
        run_cypher(cur, graph_name, q_msg, {"rows": rows})
    for rows in batched(has_msg_rows, chunk_size):
        run_cypher(cur, graph_name, q_has_msg, {"rows": rows})
    for rows in batched(authored_rows, chunk_size):
        run_cypher(cur, graph_name, q_authored, {"rows": rows})
    for rows in batched(follows_rows, chunk_size):
        run_cypher(cur, graph_name, q_follows, {"rows": rows})
    if do_terms:
        for rows in batched(mention_rows, chunk_size):
            run_cypher(cur, graph_name, q_mentions, {"rows": rows})

    cur.close()


# -------------------------
# CLI
# -------------------------

def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Build Apache AGE graph from conversations.json")
    p.add_argument("--input", required=True, help="Path to conversations.json")
    p.add_argument("--graph-name", default=os.getenv("AGE_GRAPH", "sem_graph"), help="Graph name (default: sem_graph)")

    # DB options
    p.add_argument("--db-url", default=os.getenv("DATABASE_URL"), help="Postgres URL (e.g., postgresql://user:pass@host:port/db)")
    p.add_argument("--host", default=None)
    p.add_argument("--port", type=int, default=None)
    p.add_argument("--user", default=None)
    p.add_argument("--password", default=None)
    p.add_argument("--database", default=None)

    p.add_argument("--drop-graph", action="store_true", help="Drop and recreate the graph")
    p.add_argument("--chunk-size", type=int, default=500, help="Batch size for UNWIND inserts")
    p.add_argument("--do-terms", action="store_true", help="Extract simple terms and create (:Term) + [:MENTIONS]")
    p.add_argument("--content-chars", type=int, default=400, help="Max chars of message content to store")
    return p.parse_args(argv)


def main(argv: Optional[List[str]] = None):
    args = parse_args(argv)

    conversations = load_conversations(args.input)
    print(f"Loaded {len(conversations)} conversations")

    conn = connect_db(args.db_url, args.host, args.port, args.user, args.password, args.database)
    cur = conn.cursor()
    ensure_age_and_graph(cur, args.graph_name, drop_graph=args.drop_graph)
    cur.close()

    build_graph(
        conn,
        args.graph_name,
        conversations,
        chunk_size=args.chunk_size,
        do_terms=args.do_terms,
        content_chars=args.content_chars,
    )

    conn.close()
    print("Done.")


if __name__ == "__main__":
    main()
