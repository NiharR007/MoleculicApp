use axum::{http::StatusCode, Json};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use uuid::Uuid;
use crate::db::{models::*, message_ops::*, connect::get_client};
use pgvector::Vector;

// ============================================================================
// Request/Response Types
// ============================================================================

#[derive(Debug, Deserialize)]
pub struct ContextQueryRequest {
    pub query: String,
    pub top_k: Option<usize>,
    pub max_tokens: Option<usize>, // e.g., 4000 for context window
    pub include_kg_edges: Option<bool>,
    pub retrieval_mode: Option<String>, // "hybrid" (default), "kg_only", "direct_only"
    pub provider: Option<String>,
    pub object_type: Option<String>,
    pub object_ids: Option<Vec<Uuid>>, // optional filter to specific objects
    pub min_relevance: Option<f32>,    // 0.0 - 1.0 cutoff after similarity normalization
    pub keyword_filter: Option<bool>,  // optional keyword filter on segment text
}

#[derive(Debug, Serialize)]
pub struct ContextQueryResponse {
    pub formatted_context: FormattedLLMContext,
    pub knowledge_graph_edges: Vec<KGEdgeWithContext>,
    pub query_duration_ms: u128,
    pub total_evidence_messages: usize,
    pub retrieval_stats: RetrievalStats,
}

#[derive(Debug, Serialize)]
pub struct RetrievalStats {
    pub kg_edge_matches: usize,
    pub direct_message_matches: usize,
    pub total_unique_messages: usize,
    pub retrieval_mode: String,
}

// ============================================================================
// LLM Context Query Handler
// ============================================================================

/// Query for LLM context based on a natural language query
/// This retrieves relevant segments from the digital twin schema
/// (objects/events/segments/segment_embeddings) to build LLM context.
pub async fn query_llm_context(
    Json(payload): Json<ContextQueryRequest>,
) -> Result<Json<ContextQueryResponse>, StatusCode> {
    let start = std::time::Instant::now();

    let top_k = payload.top_k.unwrap_or(10);
    let max_tokens = payload.max_tokens.unwrap_or(4000);
    let retrieval_mode = payload
        .retrieval_mode
        .as_deref()
        .unwrap_or("direct_only")
        .to_string();
    let provider_filter = payload.provider.clone();
    let object_type_filter = payload.object_type.clone();
    let object_ids_filter = payload.object_ids.clone().unwrap_or_default();
    let min_relevance = payload
        .min_relevance
        .unwrap_or(0.0_f32)
        .clamp(0.0, 1.0);
    let keyword_filter = payload.keyword_filter.unwrap_or(false);
    let object_ids_len = object_ids_filter.len();

    println!(
        "[segments] Query LLM context: query='{}' (top_k={}, max_tokens={}, mode={}, provider={:?}, object_type={:?}, object_ids={}, min_rel={:.3}, keyword_filter={})",
        payload.query,
        top_k,
        max_tokens,
        retrieval_mode,
        provider_filter,
        object_type_filter,
        object_ids_len,
        min_relevance,
        keyword_filter,
    );

    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    // Step 1: Generate embedding for the query using llama.cpp server
    use crate::etl::embed;
    let query_embedding = match embed::embed_text(&payload.query).await {
        Ok(emb) => emb,
        Err(e) => {
            eprintln!("Error generating query embedding: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    println!(
        "Generated query embedding with {} dimensions (digital twin segments)",
        query_embedding.len()
    );

    // Step 2: ANN search over segment_embeddings joined with segments
    let model_name = "nomic-embed-text-v2";
    let qvec = Vector::from(query_embedding.clone());

    let provider_param: Option<&str> = provider_filter.as_deref();
    let object_type_param: Option<&str> = object_type_filter.as_deref();
    // Represent object_ids as an optional Vec<Uuid> so it can be bound as a
    // Postgres uuid[] parameter. Empty list => no filter.
    let object_ids_param: Option<Vec<Uuid>> = if object_ids_filter.is_empty() {
        None
    } else {
        Some(object_ids_filter.clone())
    };

    let rows = match client
        .query(
            "SELECT s.segment_id, s.object_id, s.text,
                    1 - (e.embedding <=> $1) AS sim
             FROM segment_embeddings e
             JOIN segments s ON s.segment_id = e.segment_id
             JOIN objects o ON o.object_id = s.object_id
             WHERE e.model_name = $2
               AND ($4::text IS NULL OR o.provider = $4)
               AND ($5::text IS NULL OR o.object_type = $5)
               AND ($6::uuid[] IS NULL OR s.object_id = ANY($6))
             ORDER BY e.embedding <=> $1
             LIMIT $3",
            &[
                &qvec,
                &model_name,
                &(top_k as i64),
                &provider_param,
                &object_type_param,
                &object_ids_param,
            ],
        )
        .await
    {
        Ok(rows) => rows,
        Err(e) => {
            eprintln!("Error querying segment_embeddings: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    let mut message_like_results: Vec<MessageWithRelevance> = Vec::new();

    for row in rows {
        let _segment_id: i64 = row.get(0);
        let object_id: Uuid = row.get(1);
        let text: String = row.get(2);
        let raw_sim: f32 = row.get::<_, f64>(3) as f32;

        // Normalize cosine similarity from [-1, 1] to [0, 1] and clamp.
        let mut sim = (raw_sim + 1.0) / 2.0;
        if !sim.is_finite() {
            sim = 0.0;
        } else if sim < 0.0 {
            sim = 0.0;
        } else if sim > 1.0 {
            sim = 1.0;
        }

        message_like_results.push(MessageWithRelevance {
            // Segments do not have a stable message_id; we use a placeholder.
            message_id: Uuid::nil(),
            conversation_id: object_id,
            content: text,
            relevance_score: sim,
        });
    }

    // Optional similarity cutoff
    if min_relevance > 0.0 {
        let before = message_like_results.len();
        message_like_results.retain(|m| m.relevance_score >= min_relevance);
        let after = message_like_results.len();
        println!(
            "[segments] Applied min_relevance={:.3}: {} -> {} segments",
            min_relevance, before, after
        );
    }

    // Optional keyword filter on segment text
    if keyword_filter {
        let tokens: Vec<String> = payload
            .query
            .to_lowercase()
            .split_whitespace()
            .filter(|w| w.len() > 3)
            .map(|w| w.to_string())
            .collect();

        if !tokens.is_empty() {
            let before = message_like_results.len();
            let mut filtered: Vec<MessageWithRelevance> = Vec::new();

            for m in message_like_results.into_iter() {
                let lc = m.content.to_lowercase();
                if tokens.iter().any(|t| lc.contains(t)) {
                    filtered.push(m);
                }
            }

            let after = filtered.len();
            println!(
                "[segments] Applied keyword filter ({} tokens): {} -> {} segments",
                tokens.len(),
                before,
                after
            );

            message_like_results = filtered;
        }
    }

    let total_evidence_messages = message_like_results.len();

    println!(
        "[segments] Retrieved {} segments for context (mode={})",
        total_evidence_messages, retrieval_mode
    );

    let formatted = format_messages_with_scores(message_like_results, max_tokens);

    println!(
        "[segments] Formatted {} messages for LLM (est tokens={}, {:.1}% of window)",
        formatted.messages.len(),
        formatted.total_tokens_estimate,
        formatted.context_window_used
    );

    let response = ContextQueryResponse {
        formatted_context: formatted,
        knowledge_graph_edges: Vec::new(),
        query_duration_ms: start.elapsed().as_millis(),
        total_evidence_messages,
        retrieval_stats: RetrievalStats {
            kg_edge_matches: 0,
            direct_message_matches: total_evidence_messages,
            total_unique_messages: total_evidence_messages,
            retrieval_mode,
        },
    };

    Ok(Json(response))
}

// ============================================================================
// Helper Functions
// ============================================================================

/// Format messages with actual relevance scores from embedding similarity
fn format_messages_with_scores(
    messages: Vec<MessageWithRelevance>,
    max_tokens: usize,
) -> FormattedLLMContext {
    let mut llm_messages = Vec::new();
    let mut total_tokens = 0;
    let tokens_per_char = 0.25; // rough estimate: 1 token ≈ 4 chars

    // Track unique conversations
    let mut conversations = HashSet::new();

    for msg in messages.iter() {
        let estimated_tokens = (msg.content.len() as f32 * tokens_per_char) as usize;

        // Stop if we exceed token budget
        if total_tokens + estimated_tokens > max_tokens {
            println!("Reached token limit, stopping at {} messages", llm_messages.len());
            break;
        }

        conversations.insert(msg.conversation_id);

        // For digital twin segments (message_id == Uuid::nil()), treat as
        // system-level context. For legacy messages, try to parse role
        // from content prefix.
        let (role, content) = if msg.message_id.is_nil() {
            ("system".to_string(), msg.content.clone())
        } else {
            parse_message_role(&msg.content)
        };

        llm_messages.push(LLMContextMessage {
            role,
            content,
            message_id: msg.message_id,
            relevance_score: msg.relevance_score,
        });

        total_tokens += estimated_tokens;
    }

    FormattedLLMContext {
        messages: llm_messages,
        total_tokens_estimate: total_tokens,
        context_window_used: (total_tokens as f32 / max_tokens as f32) * 100.0,
        unique_conversations: conversations.len(),
    }
}

/// Format messages for LLM consumption with token budget management (legacy version)
#[allow(dead_code)]
fn format_messages_for_llm(
    messages: Vec<Message>,
    max_tokens: usize,
) -> FormattedLLMContext {
    let mut llm_messages = Vec::new();
    let mut total_tokens = 0;
    let tokens_per_char = 0.25; // rough estimate: 1 token ≈ 4 chars

    // Track unique conversations
    let mut conversations = HashSet::new();

    for (idx, msg) in messages.iter().enumerate() {
        let estimated_tokens = (msg.content.len() as f32 * tokens_per_char) as usize;

        // Stop if we exceed token budget
        if total_tokens + estimated_tokens > max_tokens {
            println!("Reached token limit at message {} of {}", idx + 1, messages.len());
            break;
        }

        conversations.insert(msg.conversation_id);

        // Calculate relevance score (higher for earlier messages in result set)
        let relevance_score = 1.0 - (idx as f32 / messages.len().max(1) as f32);

        // Parse role from message content if possible
        let (role, content) = parse_message_role(&msg.content);

        llm_messages.push(LLMContextMessage {
            role,
            content,
            message_id: msg.message_id,
            relevance_score,
        });

        total_tokens += estimated_tokens;
    }

    FormattedLLMContext {
        messages: llm_messages,
        total_tokens_estimate: total_tokens,
        context_window_used: (total_tokens as f32 / max_tokens as f32) * 100.0,
        unique_conversations: conversations.len(),
    }
}

/// Format messages for LLM (simple version without relevance scores)
/// Used when messages come from evidence_message_ids (already relevant by definition)
fn format_messages_for_llm_simple(
    messages: Vec<Message>,
    max_tokens: usize,
) -> FormattedLLMContext {
    let mut llm_messages = Vec::new();
    let mut total_tokens = 0;
    let tokens_per_char = 0.25; // rough estimate: 1 token ≈ 4 chars

    // Track unique conversations
    let mut conversations = HashSet::new();

    for msg in messages.iter() {
        let estimated_tokens = (msg.content.len() as f32 * tokens_per_char) as usize;

        // Stop if we exceed token budget
        if total_tokens + estimated_tokens > max_tokens {
            println!("Reached token limit, stopping at {} messages", llm_messages.len());
            break;
        }

        conversations.insert(msg.conversation_id);

        // Parse role from message content if possible
        let (role, content) = parse_message_role(&msg.content);

        llm_messages.push(LLMContextMessage {
            role,
            content,
            message_id: msg.message_id,
            relevance_score: 1.0, // All evidence messages are equally relevant
        });

        total_tokens += estimated_tokens;
    }

    FormattedLLMContext {
        messages: llm_messages,
        total_tokens_estimate: total_tokens,
        context_window_used: (total_tokens as f32 / max_tokens as f32) * 100.0,
        unique_conversations: conversations.len(),
    }
}

/// Parse message role from content (e.g., "user: hello" -> ("user", "hello"))
fn parse_message_role(content: &str) -> (String, String) {
    // Check if content starts with a role prefix like "user:" or "assistant:"
    let parts: Vec<&str> = content.splitn(2, ':').collect();

    if parts.len() == 2 {
        let potential_role = parts[0].trim().to_lowercase();
        if matches!(potential_role.as_str(), "user" | "assistant" | "system") {
            return (potential_role, parts[1].trim().to_string());
        }
    }

    // Default to "user" if no role prefix found
    ("user".to_string(), content.to_string())
}

// ============================================================================
// Direct Message Query Handler
// ============================================================================

#[derive(Debug, Deserialize)]
pub struct MessageQueryRequest {
    pub message_ids: Vec<Uuid>,
}

#[derive(Debug, Serialize)]
pub struct MessageQueryResponse {
    pub messages: Vec<Message>,
    pub total_found: usize,
}

/// Get full messages by their IDs
pub async fn query_messages_by_ids(
    Json(payload): Json<MessageQueryRequest>,
) -> Result<Json<MessageQueryResponse>, StatusCode> {
    println!("Querying {} message IDs", payload.message_ids.len());

    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    match get_messages_by_ids_ordered(&client, &payload.message_ids).await {
        Ok(messages) => {
            let total_found = messages.len();
            println!("Found {} messages", total_found);

            Ok(Json(MessageQueryResponse {
                messages,
                total_found,
            }))
        }
        Err(e) => {
            eprintln!("Error querying messages: {}", e);
            Err(StatusCode::INTERNAL_SERVER_ERROR)
        }
    }
}

