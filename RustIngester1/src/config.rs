use std::env;

#[derive(Clone)]
pub struct Config {
    pub db_url: String,
    pub lsh_buckets: usize,
    pub embed_model_path: Option<String>,
    pub embed_server_url: Option<String>,
    // KG retrieval tuning (all optional with safe defaults)
    pub kg_traversal_depth: usize,
    pub kg_traversal_max_edges: usize,
    pub kg_hop_penalty: f32,
    pub kg_edge_sim_threshold: f32,
    pub kg_max_evidence_per_edge: usize,
    pub kg_edge_emb_w_triple: f32,
    pub kg_relation_weights_json: Option<String>,
    pub kg_score_alpha: f32,
    pub kg_score_beta: f32,
    pub kg_score_gamma: f32,
}

impl Config {
    pub fn from_env() -> Self {
        dotenvy::dotenv().ok();
        let db_url = env::var("DATABASE_URL").expect("DATABASE_URL not set");
        let lsh_buckets = env::var("LSH_BUCKETS")
            .ok()
            .and_then(|s| s.parse::<usize>().ok())
            .unwrap_or(128);
        let embed_model_path = env::var("EMBED_MODEL_PATH").ok();
        let embed_server_url = env::var("EMBED_SERVER_URL").ok();
        // KG knobs with defaults
        let kg_traversal_depth = env::var("KG_TRAVERSAL_DEPTH").ok().and_then(|v| v.parse::<usize>().ok()).unwrap_or(0);
        let kg_traversal_max_edges = env::var("KG_TRAVERSAL_MAX_EDGES").ok().and_then(|v| v.parse::<usize>().ok()).unwrap_or(25);
        let kg_hop_penalty = env::var("KG_HOP_PENALTY").ok().and_then(|v| v.parse::<f32>().ok()).unwrap_or(0.15);
        let kg_edge_sim_threshold = env::var("KG_EDGE_SIM_THRESHOLD").ok().and_then(|v| v.parse::<f32>().ok()).unwrap_or(0.40);
        let kg_max_evidence_per_edge = env::var("KG_MAX_EVIDENCE_PER_EDGE").ok().and_then(|v| v.parse::<usize>().ok()).unwrap_or(3);
        let kg_edge_emb_w_triple = env::var("KG_EDGE_EMB_W_TRIPLE").ok().and_then(|v| v.parse::<f32>().ok()).unwrap_or(0.6);
        let kg_relation_weights_json = env::var("KG_RELATION_WEIGHTS_JSON").ok();
        let kg_score_alpha = env::var("KG_SCORE_ALPHA").ok().and_then(|v| v.parse::<f32>().ok()).unwrap_or(1.0);
        let kg_score_beta = env::var("KG_SCORE_BETA").ok().and_then(|v| v.parse::<f32>().ok()).unwrap_or(0.2);
        let kg_score_gamma = env::var("KG_SCORE_GAMMA").ok().and_then(|v| v.parse::<f32>().ok()).unwrap_or(0.1);
        
        // Log configuration on startup
        eprintln!("📋 Configuration loaded:");
        eprintln!("   DATABASE_URL: {}", if db_url.is_empty() { "NOT SET" } else { "SET" });
        eprintln!("   LSH_BUCKETS: {}", lsh_buckets);
        eprintln!("   EMBED_MODEL_PATH: {}", embed_model_path.as_deref().unwrap_or("NOT SET"));
        eprintln!("   EMBED_SERVER_URL: {}", embed_server_url.as_deref().unwrap_or("NOT SET"));
        eprintln!("   KG_TRAVERSAL_DEPTH: {}", kg_traversal_depth);
        eprintln!("   KG_MAX_EVIDENCE_PER_EDGE: {}", kg_max_evidence_per_edge);
        
        Self {
            db_url,
            lsh_buckets,
            embed_model_path,
            embed_server_url,
            kg_traversal_depth,
            kg_traversal_max_edges,
            kg_hop_penalty,
            kg_edge_sim_threshold,
            kg_max_evidence_per_edge,
            kg_edge_emb_w_triple,
            kg_relation_weights_json,
            kg_score_alpha,
            kg_score_beta,
            kg_score_gamma,
        }
    }
}
