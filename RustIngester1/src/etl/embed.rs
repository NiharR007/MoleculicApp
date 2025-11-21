use anyhow::Result;
use serde_json::json;
use std::time::Instant;

/// Approximate token count (rough heuristic: ~3 chars per token for safety)
fn estimate_token_count(text: &str) -> usize {
    // Conservative estimate: 3 chars per token (accounts for longer words, whitespace, etc.)
    (text.len() as f64 / 3.0).ceil() as usize
}

/// Split text into overlapping chunks that fit within max_tokens
/// Returns a vector of (chunk_text, chunk_index)
fn chunk_text(text: &str, max_tokens: usize, overlap_tokens: usize) -> Vec<(String, usize)> {
    let estimated_tokens = estimate_token_count(text);
    
    // If text fits, return as single chunk
    if estimated_tokens <= max_tokens {
        return vec![(text.to_string(), 0)];
    }
    
    // Calculate chunk size in characters (conservative: 3 chars per token)
    let max_chars = max_tokens * 3;
    let overlap_chars = overlap_tokens * 3;
    
    let mut chunks = Vec::new();
    let mut start = 0;
    let mut index = 0;
    
    while start < text.len() {
        let end = (start + max_chars).min(text.len());
        
        // Try to find a good break point (sentence, newline, or space)
        let chunk_end = if end < text.len() {
            // Look for sentence boundary within last 20% of chunk
            let search_start = start + (max_chars * 4 / 5);
            if let Some(pos) = text[search_start..end].rfind(&['.', '!', '?', '\n'][..]) {
                search_start + pos + 1
            } else if let Some(pos) = text[search_start..end].rfind(' ') {
                search_start + pos
            } else {
                end
            }
        } else {
            end
        };
        
        chunks.push((text[start..chunk_end].to_string(), index));
        
        if chunk_end >= text.len() {
            break;
        }
        
        // Move start forward, accounting for overlap
        start = chunk_end.saturating_sub(overlap_chars);
        index += 1;
    }
    
    chunks
}

/// Generate embedding for text using llama.cpp HTTP server
/// Falls back to placeholder if server is not configured
/// For large texts (>400 tokens), automatically chunks and returns embedding of first chunk
pub async fn embed_text(text: &str) -> Result<Vec<f32>> {
    let start = Instant::now();
    let cfg = crate::config::Config::from_env();
    
    let estimated_tokens = estimate_token_count(text);
    eprintln!("🔍 embed_text called with text length: {} chars (~{} tokens)", text.len(), estimated_tokens);
    eprintln!("   First 50 chars: {}", &text.chars().take(50).collect::<String>());
    
    // Check if chunking is needed
    let max_tokens = 400; // Safe limit for 512 context
    let text_to_embed = if estimated_tokens > max_tokens {
        eprintln!("   📐 Text exceeds {} tokens, using first chunk", max_tokens);
        let chunks = chunk_text(text, max_tokens, 50);
        chunks[0].0.clone()
    } else {
        text.to_string()
    };
    
    // Try to use HTTP server first
    if let Some(server_url) = cfg.embed_server_url {
        eprintln!("🌐 Attempting HTTP embedding via: {}", server_url);
        match embed_via_http(&server_url, &text_to_embed).await {
            Ok(embedding) => {
                let duration = start.elapsed();
                eprintln!("✅ HTTP embedding successful:");
                eprintln!("   Dimension: {}", embedding.len());
                eprintln!("   Duration: {:?}", duration);
                eprintln!("   First 5 values: {:?}", &embedding[..5.min(embedding.len())]);
                return Ok(embedding);
            }
            Err(e) => {
                eprintln!("❌ HTTP embedding failed: {}", e);
                eprintln!("   Error details: {:?}", e);
                eprintln!("   Falling back to placeholder embeddings");
            }
        }
    } else {
        eprintln!("⚠️  EMBED_SERVER_URL not set in .env");
        eprintln!("   Add: EMBED_SERVER_URL=http://localhost:8080");
    }
    
    // Fallback to placeholder
    eprintln!("⚠️  Using placeholder embeddings (all 0.1)");
    Ok(vec![0.1f32; 768])
}

async fn embed_via_http(server_url: &str, text: &str) -> Result<Vec<f32>> {
    let start = Instant::now();
    
    eprintln!("   → Building HTTP client...");
    let client = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(30))
        .build()
        .map_err(|e| {
            eprintln!("   ❌ Failed to build HTTP client: {}", e);
            e
        })?;
    
    let endpoint = format!("{}/embedding", server_url);
    eprintln!("   → Sending POST request to: {}", endpoint);
    
    let payload = json!({ "content": text });
    eprintln!("   → Payload length: {} chars", text.len());
    
    let response = client
        .post(&endpoint)
        .json(&payload)
        .send()
        .await
        .map_err(|e| {
            eprintln!("   ❌ HTTP request failed: {}", e);
            eprintln!("      Is the llama.cpp server running on {}?", server_url);
            e
        })?;
    
    let status = response.status();
    eprintln!("   → Response status: {}", status);
    
    if !status.is_success() {
        let body = response.text().await?;
        eprintln!("   ❌ Server returned error body: {}", body);
        return Err(anyhow::anyhow!(
            "Embedding server returned {}: {}", 
            status, 
            body
        ));
    }
    
    eprintln!("   → Parsing JSON response...");
    let result: serde_json::Value = response.json().await.map_err(|e| {
        eprintln!("   ❌ Failed to parse JSON: {}", e);
        e
    })?;
    
    // llama.cpp server returns: [{"index": 0, "embedding": [[...values...]]}]
    // We need to extract the first item's embedding array
    eprintln!("   → Extracting embedding from response...");
    
    let embedding = if let Some(arr) = result.as_array() {
        // Response is an array, get first item
        eprintln!("   → Response is array with {} items", arr.len());
        arr.get(0)
            .and_then(|item| item["embedding"].as_array())
            .and_then(|emb_arr| emb_arr.get(0))
            .and_then(|inner| inner.as_array())
            .ok_or_else(|| {
                eprintln!("   ❌ Unexpected array structure");
                eprintln!("      Response: {}", serde_json::to_string(&result).unwrap_or_default());
                anyhow::anyhow!("Unexpected array structure in response")
            })?
    } else if let Some(obj) = result.as_object() {
        // Response is an object, try direct embedding field
        eprintln!("   → Response is object with keys: {:?}", obj.keys().collect::<Vec<_>>());
        result["embedding"]
            .as_array()
            .ok_or_else(|| {
                eprintln!("   ❌ No 'embedding' field in response");
                eprintln!("      Response: {}", serde_json::to_string(&result).unwrap_or_default());
                anyhow::anyhow!("No 'embedding' field in response")
            })?
    } else {
        eprintln!("   ❌ Response is neither array nor object");
        return Err(anyhow::anyhow!("Invalid response format"));
    };
    
    let embedding: Vec<f32> = embedding
        .iter()
        .map(|v| v.as_f64().ok_or_else(|| anyhow::anyhow!("Invalid embedding value")))
        .collect::<Result<Vec<f64>>>()?
        .into_iter()
        .map(|f| f as f32)
        .collect();
    
    let duration = start.elapsed();
    eprintln!("   ✅ Embedding extracted successfully in {:?}", duration);
    
    Ok(embedding)
}
