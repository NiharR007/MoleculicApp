use axum::{
    extract::Path,
    http::StatusCode,
    Json,
};
use crate::api::models::*;
use crate::db;
use crate::ingest;
use crate::db::{connect::get_client, graph, vector, twin_ops};

/// Health check endpoint
pub async fn health_check() -> Result<Json<StatusResponse>, (StatusCode, Json<ErrorResponse>)> {
    match get_system_status().await {
        Ok(status) => Ok(Json(status)),
        Err(e) => Err((
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(ErrorResponse::new("health_check_failed", e.to_string())),
        )),
    }
}

// ============================================================================
// Digital Twin Inspection Handlers
// ============================================================================

#[derive(serde::Deserialize)]
pub struct ObjectsQuery {
    pub provider: Option<String>,
    pub object_type: Option<String>,
}

#[derive(serde::Serialize)]
pub struct ObjectSummary {
    pub object_id: String,
    pub provider: String,
    pub title: Option<String>,
}

#[derive(serde::Serialize)]
pub struct ObjectsListResponse {
    pub objects: Vec<ObjectSummary>,
}

pub async fn list_objects_handler(
    axum::extract::Query(q): axum::extract::Query<ObjectsQuery>,
) -> Result<Json<ObjectsListResponse>, StatusCode> {
    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    let results = match twin_ops::list_objects(
        &client,
        q.provider.as_deref(),
        q.object_type.as_deref(),
    )
    .await
    {
        Ok(v) => v,
        Err(e) => {
            eprintln!("Error listing objects: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    let objects = results
        .into_iter()
        .map(|(id, provider, title)| ObjectSummary {
            object_id: id.to_string(),
            provider,
            title,
        })
        .collect();

    Ok(Json(ObjectsListResponse { objects }))
}

#[derive(serde::Serialize)]
pub struct EventSummary {
    pub event_id: String,
    pub event_type: String,
    pub position: i32,
    pub text: String,
}

#[derive(serde::Serialize)]
pub struct EventsListResponse {
    pub object_id: String,
    pub events: Vec<EventSummary>,
}

pub async fn list_events_handler(
    axum::extract::Path(object_id): axum::extract::Path<uuid::Uuid>,
) -> Result<Json<EventsListResponse>, StatusCode> {
    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    let results = match twin_ops::list_events_for_object(&client, object_id).await {
        Ok(v) => v,
        Err(e) => {
            eprintln!("Error listing events for {}: {}", object_id, e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    let events = results
        .into_iter()
        .map(|(eid, etype, pos, text)| EventSummary {
            event_id: eid.to_string(),
            event_type: etype,
            position: pos,
            text,
        })
        .collect();

    Ok(Json(EventsListResponse {
        object_id: object_id.to_string(),
        events,
    }))
}

#[derive(serde::Serialize)]
pub struct SegmentSummary {
    pub segment_id: i64,
    pub position: i32,
    pub text: String,
}

#[derive(serde::Serialize)]
pub struct SegmentsListResponse {
    pub object_id: String,
    pub segments: Vec<SegmentSummary>,
}

pub async fn list_segments_handler(
    axum::extract::Path(object_id): axum::extract::Path<uuid::Uuid>,
) -> Result<Json<SegmentsListResponse>, StatusCode> {
    let client = match get_client().await {
        Ok(c) => c,
        Err(e) => {
            eprintln!("Failed to connect to database: {}", e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    let results = match twin_ops::list_segments_for_object(&client, object_id).await {
        Ok(v) => v,
        Err(e) => {
            eprintln!("Error listing segments for {}: {}", object_id, e);
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };

    let segments = results
        .into_iter()
        .map(|(sid, pos, text)| SegmentSummary {
            segment_id: sid,
            position: pos,
            text,
        })
        .collect();

    Ok(Json(SegmentsListResponse {
        object_id: object_id.to_string(),
        segments,
    }))
}

async fn get_system_status() -> anyhow::Result<StatusResponse> {
    tracing::info!("🔍 Starting system status check");
    
    let client = db::connect::get_client().await.map_err(|e| {
        tracing::error!("❌ Failed to get database client: {}", e);
        e
    })?;
    
    tracing::info!("✅ Database client connected");
    
    // Get session count (explicitly use ag_catalog schema)
    let session_count = match client
        .query_one("SELECT COUNT(*) FROM ag_catalog.sessions", &[])
        .await {
            Ok(row) => {
                let count = row.get::<_, i64>(0);
                tracing::info!("✅ Session count: {}", count);
                count
            },
            Err(e) => {
                tracing::warn!("⚠️  Failed to get session count: {}", e);
                0
            }
        };
    
    // Get knowledge graph nodes count
    let node_count = match client
        .query_one("SELECT COUNT(*) FROM kg_nodes", &[])
        .await {
            Ok(row) => {
                let count = row.get::<_, i64>(0);
                tracing::info!("✅ KG nodes count: {}", count);
                count
            },
            Err(e) => {
                tracing::warn!("⚠️  Failed to get KG nodes count: {}", e);
                0
            }
        };
    
    // Get knowledge graph edges count
    let edge_count = match client
        .query_one("SELECT COUNT(*) FROM kg_edges", &[])
        .await {
            Ok(row) => {
                let count = row.get::<_, i64>(0);
                tracing::info!("✅ KG edges count: {}", count);
                count
            },
            Err(e) => {
                tracing::warn!("⚠️  Failed to get KG edges count: {}", e);
                0
            }
        };
    
    tracing::info!("✅ System status check completed");
    
    Ok(StatusResponse {
        status: "healthy".to_string(),
        database: "connected".to_string(),
        age_extension: "loaded".to_string(),
        graph_name: "sem_graph".to_string(),
        total_sessions: session_count,
        total_nodes: node_count,
        total_edges: edge_count,
    })
}

/// Ingest a single session graph
pub async fn ingest_session(
    Json(payload): Json<IngestSessionRequest>,
) -> Result<Json<IngestSessionResponse>, (StatusCode, Json<ErrorResponse>)> {
    match ingest::ingest_session_graph(&payload.session_id, &payload.graph).await {
        Ok(stats) => Ok(Json(stats.into())),
        Err(e) => Err((
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(ErrorResponse::new("ingestion_failed", e.to_string())),
        )),
    }
}

/// Ingest batch of sessions
pub async fn ingest_batch(
    Json(payload): Json<IngestBatchRequest>,
) -> Result<Json<IngestBatchResponse>, (StatusCode, Json<ErrorResponse>)> {
    match ingest::ingest_knowledge_graph_data(&payload.sessions).await {
        Ok(stats) => Ok(Json(stats.into())),
        Err(e) => Err((
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(ErrorResponse::new("batch_ingestion_failed", e.to_string())),
        )),
    }
}

/// Query similar edges
pub async fn query_similar(
    Json(payload): Json<QuerySimilarRequest>,
) -> Result<Json<QuerySimilarResponse>, (StatusCode, Json<ErrorResponse>)> {
    match query_similar_edges(&payload.query, payload.top_k, payload.threshold).await {
        Ok(results) => Ok(Json(QuerySimilarResponse {
            count: results.len(),
            results,
        })),
        Err(e) => Err((
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(ErrorResponse::new("query_failed", e.to_string())),
        )),
    }
}

async fn query_similar_edges(
    query: &str,
    top_k: i64,
    threshold: Option<f32>,
) -> anyhow::Result<Vec<SimilarityResult>> {
    use crate::{config::Config, etl::{embed, lsh::Lsh}};
    
    let cfg = Config::from_env();
    let client = db::connect::get_client().await?;
    
    // Generate query embedding
    let query_vec = embed::embed_text(query).await?;
    let lsh = Lsh::new(query_vec.len(), cfg.lsh_buckets);
    let bucket = lsh.hash(&query_vec) as i32;
    
    eprintln!("🔍 Query similarity search (API handler):");
    eprintln!("   Query text: {}", query);
    eprintln!("   Query bucket: {}", bucket);
    eprintln!("   LSH buckets config: {}", cfg.lsh_buckets);
    
    // Get all vectors in the same LSH bucket with session info
    let sql = "SELECT triplet_id, vec, session_id, edge_text FROM embeddings WHERE lsh_bucket = $1";
    let rows = client.query(sql, &[&bucket]).await?;
    
    eprintln!("   Found {} embeddings in bucket {}", rows.len(), bucket);
    
    // If no results in the specific bucket, fall back to searching all embeddings
    let rows = if rows.is_empty() {
        eprintln!("   ⚠️  Bucket {} is empty, searching ALL embeddings as fallback", bucket);
        let sql_all = "SELECT triplet_id, vec, session_id, edge_text FROM embeddings LIMIT 1000";
        let all_rows = client.query(sql_all, &[]).await?;
        eprintln!("   Found {} total embeddings in database", all_rows.len());
        
        // Show bucket distribution
        let bucket_count_sql = "SELECT lsh_bucket, COUNT(*) FROM embeddings GROUP BY lsh_bucket ORDER BY lsh_bucket";
        let bucket_rows = client.query(bucket_count_sql, &[]).await?;
        eprintln!("   Bucket distribution:");
        for br in bucket_rows.iter().take(10) {
            let b: i32 = br.get(0);
            let count: i64 = br.get(1);
            eprintln!("      Bucket {}: {} embeddings", b, count);
        }
        if bucket_rows.len() > 10 {
            eprintln!("      ... and {} more buckets", bucket_rows.len() - 10);
        }
        
        all_rows
    } else {
        rows
    };
    
    let mut results = Vec::new();
    for row in rows {
        let triplet_id: i64 = row.get(0);
        let vec_json: String = row.get(1);
        let session_id: Option<String> = row.get(2);
        let edge_text: Option<String> = row.get(3);
        
        let stored_vec: Vec<f32> = serde_json::from_str(&vec_json)?;
        
        // Calculate similarity
        let similarity = cosine_similarity(&query_vec, &stored_vec);
        let distance = 1.0 - similarity;
        
        // Apply threshold if specified
        if let Some(thresh) = threshold {
            if similarity < thresh {
                continue;
            }
        }
        
        // Get evidence for this edge
        let evidence_rows = client
            .query(
                "SELECT evidence_message_id FROM edge_evidence WHERE edge_id = $1",
                &[&triplet_id],
            )
            .await?;
        
        let evidence_message_ids: Vec<String> = evidence_rows
            .iter()
            .map(|r| r.get::<_, String>(0))
            .collect();
        
        // Parse edge text (format: "source relation target")
        let edge = if let Some(text) = edge_text {
            parse_edge_text(&text)
        } else {
            EdgeResult {
                source: "unknown".to_string(),
                relation: "unknown".to_string(),
                target: "unknown".to_string(),
            }
        };
        
        results.push(SimilarityResult {
            session_id: session_id.unwrap_or_else(|| "unknown".to_string()),
            edge,
            similarity,
            distance,
            evidence_message_ids,
        });
    }
    
    // Sort by similarity (descending) and take top k
    results.sort_by(|a, b| b.similarity.partial_cmp(&a.similarity).unwrap());
    results.truncate(top_k as usize);
    
    eprintln!("   Returning {} results", results.len());
    if !results.is_empty() {
        eprintln!("   Top result: similarity={:.4}, edge={} {} {}", 
            results[0].similarity,
            results[0].edge.source,
            results[0].edge.relation,
            results[0].edge.target
        );
    }
    
    Ok(results)
}

fn cosine_similarity(a: &[f32], b: &[f32]) -> f32 {
    let dot_product: f32 = a.iter().zip(b.iter()).map(|(x, y)| x * y).sum();
    let norm_a: f32 = a.iter().map(|x| x * x).sum::<f32>().sqrt();
    let norm_b: f32 = b.iter().map(|x| x * x).sum::<f32>().sqrt();
    if norm_a == 0.0 || norm_b == 0.0 {
        0.0
    } else {
        dot_product / (norm_a * norm_b)
    }
}

fn parse_edge_text(text: &str) -> EdgeResult {
    let parts: Vec<&str> = text.split_whitespace().collect();
    if parts.len() >= 3 {
        EdgeResult {
            source: parts[0].to_string(),
            relation: parts[1].to_string(),
            target: parts[2..].join(" "),
        }
    } else {
        EdgeResult {
            source: "unknown".to_string(),
            relation: "unknown".to_string(),
            target: "unknown".to_string(),
        }
    }
}

/// Get session graph by ID
pub async fn get_session(
    Path(session_id): Path<String>,
) -> Result<Json<SessionGraphResponse>, (StatusCode, Json<ErrorResponse>)> {
    match retrieve_session_graph(&session_id).await {
        Ok(graph) => Ok(Json(SessionGraphResponse { session_id, graph })),
        Err(e) => Err((
            StatusCode::NOT_FOUND,
            Json(ErrorResponse::new("session_not_found", e.to_string())),
        )),
    }
}

async fn retrieve_session_graph(_session_id: &str) -> anyhow::Result<crate::etl::parser::SessionGraph> {
    // This is a placeholder - you would need to implement graph retrieval from AGE
    // For now, return an empty graph
    Ok(crate::etl::parser::SessionGraph {
        nodes: vec![],
        edges: vec![],
    })
}

/// Execute custom Cypher query
pub async fn execute_cypher(
    Json(payload): Json<CypherQueryRequest>,
) -> Result<Json<serde_json::Value>, (StatusCode, Json<ErrorResponse>)> {
    match run_cypher_query(&payload.query).await {
        Ok(results) => Ok(Json(serde_json::json!({
            "results": results,
            "count": results.as_array().map(|a| a.len()).unwrap_or(0)
        }))),
        Err(e) => Err((
            StatusCode::BAD_REQUEST,
            Json(ErrorResponse::new("cypher_query_failed", e.to_string())),
        )),
    }
}

async fn run_cypher_query(query: &str) -> anyhow::Result<serde_json::Value> {
    let client = db::connect::get_client().await?;
    
    let cypher = format!(
        "SELECT * FROM ag_catalog.cypher('sem_graph'::name, $$
         {}
         $$::cstring) AS (result ag_catalog.agtype);",
        query
    );
    
    let rows = client.query(&cypher, &[]).await?;
    let results: Vec<String> = rows.iter().map(|r| r.get::<_, String>(0)).collect();
    
    Ok(serde_json::json!(results))
}
