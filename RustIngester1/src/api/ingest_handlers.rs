use axum::{http::StatusCode, Json};
use serde::Deserialize;
use uuid::Uuid;
use crate::db::{models::*, message_ops::*, kg_ops::*, connect::get_client, twin_ops};

// ============================================================================
// Request/Response Types
// ============================================================================

#[derive(Debug, Deserialize)]
pub struct BatchMessageIngestRequest {
    #[serde(flatten)]
    pub turns: Vec<TurnEmbedding>,
}

// ============================================================================
// Message Ingestion Handler
// ============================================================================

/// Ingest messages with their full embeddings from turn_embeddings.json
pub async fn ingest_turn_embeddings(
    Json(payload): Json<Vec<TurnEmbedding>>,
) -> Result<Json<IngestResponse>, StatusCode> {
    let start = std::time::Instant::now();
    let total_processed = payload.len();

    println!("Starting ingestion of {} turn embeddings", total_processed);

    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    match batch_insert_messages(&client, &payload).await {
        Ok((count, errors)) => {
            println!("Successfully ingested {} messages", count);
            
            Ok(Json(IngestResponse {
                success: errors.is_empty(),
                total_processed,
                total_inserted: count,
                duration_ms: start.elapsed().as_millis(),
                errors,
            }))
        }
        Err(e) => {
            eprintln!("Error during batch insert: {}", e);
            Err(StatusCode::INTERNAL_SERVER_ERROR)
        }
    }
}

// ============================================================================
// Knowledge Graph Ingestion Handler
// ============================================================================

/// Ingest knowledge graph data from enhanced_pipeline_full_results.json
pub async fn ingest_knowledge_graph(
    Json(payload): Json<ConversationKnowledgeGraph>,
) -> Result<Json<IngestResponse>, StatusCode> {
    let start = std::time::Instant::now();
    
    let total_processed: usize = payload.conversations.values()
        .map(|kg| kg.nodes.len() + kg.edges.len())
        .sum();

    println!("Starting ingestion of knowledge graph with {} conversations", 
        payload.conversations.len());

    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    match batch_insert_knowledge_graph(&client, payload).await {
        Ok((nodes, edges, errors)) => {
            println!("Successfully ingested {} nodes and {} edges", nodes, edges);
            
            Ok(Json(IngestResponse {
                success: errors.is_empty(),
                total_processed,
                total_inserted: nodes + edges,
                duration_ms: start.elapsed().as_millis(),
                errors,
            }))
        }
        Err(e) => {
            eprintln!("Error during knowledge graph insert: {}", e);
            Err(StatusCode::INTERNAL_SERVER_ERROR)
        }
    }
}

// ============================================================================
// Statistics Handler
// ============================================================================

/// Get statistics about ingested data
pub async fn get_statistics() -> Result<Json<serde_json::Value>, StatusCode> {
    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    match get_kg_statistics(&client).await {
        Ok(stats) => Ok(Json(stats)),
        Err(e) => {
            eprintln!("Error fetching statistics: {}", e);
            Err(StatusCode::INTERNAL_SERVER_ERROR)
        }
    }
}

// ============================================================================
// ChatGPT Conversations Ingestion (Digital Twin Schema)
// ============================================================================

/// Ingest ChatGPT conversations from Data/conversations.json into
/// objects/events/segments using the digital twin schema.
pub async fn ingest_chatgpt_conversations() -> Result<Json<IngestResponse>, StatusCode> {
    let start = std::time::Instant::now();

    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    // Single-owner setup for now (represents "self")
    let owner_id = Uuid::nil();
    // Allow overriding the conversations file path via CONVERSATIONS_PATH,
    // defaulting to a repo-relative path for local runs.
    let path = std::env::var("CONVERSATIONS_PATH")
        .unwrap_or_else(|_| "Data/conversations.json".to_string());

    let (conv_count, event_count, segment_count, errors) = match twin_ops::import_chatgpt_conversations_from_file(
        &client,
        path.as_str(),
        owner_id,
    ).await {
        Ok(res) => res,
        Err(e) => {
            eprintln!("Error importing conversations from {}: {}", path, e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    println!(
        "Ingested {} conversations ({} events, {} segments) from {}",
        conv_count, event_count, segment_count, path
    );

    Ok(Json(IngestResponse {
        success: errors.is_empty(),
        total_processed: conv_count,
        total_inserted: segment_count,
        duration_ms: start.elapsed().as_millis(),
        errors,
    }))
}

// ============================================================================
// Segment Embedding Worker Trigger
// ============================================================================

/// Embed a batch of segments that do not yet have embeddings for the
/// configured Nomic v2 model.
pub async fn embed_missing_segments() -> Result<Json<IngestResponse>, StatusCode> {
    let start = std::time::Instant::now();

    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    let model_name = "nomic-embed-text-v2";
    // Use a high limit so a single call typically embeds all remaining segments.
    let limit: i64 = 10_000;

    let (embedded, errors) = match twin_ops::embed_missing_segments_for_model(&client, model_name, limit).await {
        Ok(res) => res,
        Err(e) => {
            eprintln!("Error embedding segments: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    println!(
        "Embedded {} segments for model {} (limit {})",
        embedded, model_name, limit
    );

    Ok(Json(IngestResponse {
        success: errors.is_empty(),
        total_processed: embedded,
        total_inserted: embedded,
        duration_ms: start.elapsed().as_millis(),
        errors,
    }))
}

