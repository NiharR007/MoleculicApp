use anyhow::Result;
use serde::{Deserialize, Serialize};
use serde::de::Deserializer;
use serde_json::Value;
use std::collections::HashMap;
use tokio_postgres::Client;
use uuid::Uuid;
use pgvector::Vector;

use crate::etl::embed;

/// Internal model for ChatGPT export conversations.json
#[derive(Debug, Deserialize)]
struct ChatGptConversation {
    pub title: Option<String>,
    pub create_time: Option<f64>,
    pub update_time: Option<f64>,
    pub mapping: HashMap<String, ChatGptNode>,

    #[serde(flatten)]
    pub extra: HashMap<String, Value>,
}

#[derive(Debug, Deserialize)]
struct ChatGptNode {
    pub id: String,
    pub message: Option<ChatGptMessage>,
    pub parent: Option<String>,
    pub children: Vec<String>,
}

#[derive(Debug, Deserialize, Serialize)]
struct ChatGptMessage {
    pub id: String,
    pub author: ChatGptAuthor,
    pub create_time: Option<f64>,
    pub update_time: Option<f64>,
    pub content: ChatGptContent,

    #[serde(default)]
    pub metadata: Value,
}

#[derive(Debug, Deserialize, Serialize)]
struct ChatGptAuthor {
    pub role: String,
    pub name: Option<String>,

    #[serde(default)]
    pub metadata: Value,
}

#[derive(Debug, Deserialize, Serialize)]
struct ChatGptContent {
    pub content_type: String,

    #[serde(default, deserialize_with = "deserialize_parts_as_strings")]
    pub parts: Vec<String>,
}

fn deserialize_parts_as_strings<'de, D>(deserializer: D) -> Result<Vec<String>, D::Error>
where
    D: Deserializer<'de>,
{
    let raw_values: Vec<Value> = match Vec::<Value>::deserialize(deserializer) {
        Ok(v) => v,
        Err(e) => return Err(e),
    };

    let parts = raw_values
        .into_iter()
        .map(|v| match v {
            Value::String(s) => s,
            Value::Object(obj) => {
                if let Some(Value::String(s)) = obj.get("text") {
                    s.clone()
                } else if let Some(Value::String(s)) = obj.get("content") {
                    s.clone()
                } else {
                    // Fallback: JSON-encode the object so we don't lose information.
                    Value::Object(obj).to_string()
                }
            }
            other => other.to_string(),
        })
        .collect();

    Ok(parts)
}

#[derive(Debug, Clone)]
struct FlatEvent {
    pub event_id: Uuid,
    pub role: String,
    pub position: i32,
    pub text: String,
    pub created_at: Option<f64>,
    pub raw_event: Value,
}

/// Import ChatGPT conversations.json into objects/events/segments.
/// Returns (conversations, events, segments, errors).
pub async fn import_chatgpt_conversations_from_file(
    client: &Client,
    path: &str,
    owner_id: Uuid,
) -> Result<(usize, usize, usize, Vec<String>)> {
    let started = std::time::Instant::now();
    let mut total_conversations = 0usize;
    let mut total_events = 0usize;
    let mut total_segments = 0usize;
    let mut errors = Vec::new();

    let data = tokio::fs::read_to_string(path).await?;
    let conversations: Vec<ChatGptConversation> = match serde_json::from_str(&data) {
        Ok(v) => v,
        Err(e) => {
            errors.push(format!("Failed to parse conversations.json: {e}"));
            return Ok((0, 0, 0, errors));
        }
    };

    for conv in conversations.iter() {
        match import_single_conversation(client, &conv, owner_id).await {
            Ok((ev_count, seg_count)) => {
                total_conversations += 1;
                total_events += ev_count as usize;
                total_segments += seg_count as usize;
            }
            Err(e) => {
                errors.push(format!("Conversation import error: {e}"));
            }
        }
    }

    let elapsed = started.elapsed();
    eprintln!(
        "Imported {} conversations ({} events, {} segments) in {:?}",
        total_conversations, total_events, total_segments, elapsed
    );

    Ok((total_conversations, total_events, total_segments, errors))
}

async fn import_single_conversation(
    client: &Client,
    conv: &ChatGptConversation,
    owner_id: Uuid,
) -> Result<(i64, i64)> {
    // Generate a fresh object_id; store any original id in raw_meta if needed
    let object_id = Uuid::new_v4();

    let provider = "chatgpt";
    let object_type = "chat_conversation";

    let raw_meta = serde_json::to_value(conv.extra.clone()).unwrap_or(Value::Null);

    let (created_at, updated_at) = (conv.create_time, conv.update_time);

    // Insert object
    client
        .execute(
            "INSERT INTO objects (object_id, owner_id, provider, object_type, external_id, title, created_at, updated_at, raw_meta)
             VALUES ($1, $2, $3, $4, $5, $6, NOW(), NOW(), $7)
             ON CONFLICT (object_id) DO NOTHING",
            &[
                &object_id,
                &owner_id,
                &provider,
                &object_type,
                &None::<&str>,
                &conv.title,
                &raw_meta,
            ],
        )
        .await?;

    // Build flat events from mapping
    let events = build_flat_events(conv);

    // Insert events
    for ev in &events {
        let json_raw = serde_json::to_value(&ev.raw_event).unwrap_or(Value::Null);
        client
            .execute(
                "INSERT INTO events (event_id, object_id, event_type, actor_type, actor_id, position, parent_event_id, created_at, text, raw_event)
                 VALUES ($1, $2, $3, $4, $5, $6, NULL, NOW(), $7, $8)
                 ON CONFLICT (event_id) DO NOTHING",
                &[
                    &ev.event_id,
                    &object_id,
                    &ev.role,
                    &ev.role,
                    &None::<&str>,
                    &ev.position,
                    &ev.text,
                    &json_raw,
                ],
            )
            .await?;
    }

    // Build segments as user+assistant chat turns
    let mut segment_pos: i32 = 0;
    let mut idx = 0usize;
    let mut segment_count: i64 = 0;

    while idx < events.len() {
        let ev = &events[idx];
        if ev.role == "user" {
            let mut text = String::new();
            text.push_str("User: ");
            text.push_str(&ev.text);

            let start_event_id = ev.event_id;
            let mut end_event_id = ev.event_id;

            if idx + 1 < events.len() && events[idx + 1].role == "assistant" {
                let reply = &events[idx + 1];
                text.push_str("\nAssistant: ");
                text.push_str(&reply.text);
                end_event_id = reply.event_id;
                idx += 1; // consume assistant
            }

            client
                .execute(
                    "INSERT INTO segments (object_id, segment_type, start_event_id, end_event_id, position, text)
                     VALUES ($1, $2, $3, $4, $5, $6)",
                    &[
                        &object_id,
                        &"chat_turn",
                        &start_event_id,
                        &end_event_id,
                        &segment_pos,
                        &text,
                    ],
                )
                .await?;

            segment_pos += 1;
            segment_count += 1;
        }
        idx += 1;
    }

    Ok((events.len() as i64, segment_count))
}

fn build_flat_events(conv: &ChatGptConversation) -> Vec<FlatEvent> {
    let mut out = Vec::new();

    // Collect all messages from mapping
    let mut msgs: Vec<&ChatGptMessage> = conv
        .mapping
        .values()
        .filter_map(|node| node.message.as_ref())
        .collect();

    // Sort by create_time if available
    msgs.sort_by(|a, b| match (a.create_time, b.create_time) {
        (Some(ta), Some(tb)) => ta.partial_cmp(&tb).unwrap_or(std::cmp::Ordering::Equal),
        (Some(_), None) => std::cmp::Ordering::Less,
        (None, Some(_)) => std::cmp::Ordering::Greater,
        (None, None) => std::cmp::Ordering::Equal,
    });

    for (idx, msg) in msgs.into_iter().enumerate() {
        let event_id = Uuid::parse_str(&msg.id).unwrap_or_else(|_| Uuid::new_v4());
        let text = msg.content.parts.join("\n");
        let raw_event = serde_json::to_value(msg).unwrap_or(Value::Null);

        out.push(FlatEvent {
            event_id,
            role: msg.author.role.clone(),
            position: idx as i32,
            text,
            created_at: msg.create_time,
            raw_event,
        });
    }

    out
}

/// Embed up to `limit` segments that do not yet have an embedding for `model_name`.
/// Returns (embedded_count, errors).
pub async fn embed_missing_segments_for_model(
    client: &Client,
    model_name: &str,
    limit: i64,
) -> Result<(usize, Vec<String>)> {
    let mut errors = Vec::new();

    let rows = client
        .query(
            "SELECT s.segment_id, s.text
             FROM segments s
             LEFT JOIN segment_embeddings e
               ON e.segment_id = s.segment_id AND e.model_name = $1
             WHERE e.segment_id IS NULL
             ORDER BY s.segment_id
             LIMIT $2",
            &[&model_name, &limit],
        )
        .await?;

    if rows.is_empty() {
        return Ok((0, errors));
    }

    let mut embedded = 0usize;

    for row in rows {
        let segment_id: i64 = row.get(0);
        let text: String = row.get(1);

        match embed::embed_text(&text).await {
            Ok(vec_f32) => {
                let embedding_vec = Vector::from(vec_f32);
                if let Err(e) = client
                    .execute(
                        "INSERT INTO segment_embeddings (segment_id, model_name, embedding)
                         VALUES ($1, $2, $3)
                         ON CONFLICT (segment_id, model_name)
                         DO UPDATE SET embedding = EXCLUDED.embedding",
                        &[&segment_id, &model_name, &embedding_vec],
                    )
                    .await
                {
                    let msg = format!("Failed to store embedding for segment {}: {}", segment_id, e);
                    eprintln!("{}", msg);
                    errors.push(msg);
                } else {
                    embedded += 1;
                }
            }
            Err(e) => {
                let msg = format!("Failed to embed segment {}: {}", segment_id, e);
                eprintln!("{}", msg);
                errors.push(msg);
            }
        }
    }

    Ok((embedded, errors))
}

// ============================================================================
// Read-only inspection helpers
// ============================================================================

pub async fn list_objects(
    client: &Client,
    provider: Option<&str>,
    object_type: Option<&str>,
) -> Result<Vec<(Uuid, String, Option<String>)>> {
    let rows = client
        .query(
            "SELECT object_id, provider, title
             FROM objects
             WHERE ($1::text IS NULL OR provider = $1)
               AND ($2::text IS NULL OR object_type = $2)
             ORDER BY created_at DESC
             LIMIT 200",
            &[&provider, &object_type],
        )
        .await?;

    let mut out = Vec::new();
    for row in rows {
        let id: Uuid = row.get(0);
        let prov: String = row.get(1);
        let title: Option<String> = row.get(2);
        out.push((id, prov, title));
    }

    Ok(out)
}

pub async fn list_events_for_object(
    client: &Client,
    object_id: Uuid,
) -> Result<Vec<(Uuid, String, i32, String)>> {
    let rows = client
        .query(
            "SELECT event_id, event_type, position, text
             FROM events
             WHERE object_id = $1
             ORDER BY position ASC
             LIMIT 500",
            &[&object_id],
        )
        .await?;

    let mut out = Vec::new();
    for row in rows {
        let eid: Uuid = row.get(0);
        let etype: String = row.get(1);
        let pos: i32 = row.get(2);
        let text: String = row.get(3);
        out.push((eid, etype, pos, text));
    }

    Ok(out)
}

pub async fn list_segments_for_object(
    client: &Client,
    object_id: Uuid,
) -> Result<Vec<(i64, i32, String)>> {
    let rows = client
        .query(
            "SELECT segment_id, position, text
             FROM segments
             WHERE object_id = $1
             ORDER BY position ASC
             LIMIT 500",
            &[&object_id],
        )
        .await?;

    let mut out = Vec::new();
    for row in rows {
        let sid: i64 = row.get(0);
        let pos: i32 = row.get(1);
        let text: String = row.get(2);
        out.push((sid, pos, text));
    }

    Ok(out)
}
