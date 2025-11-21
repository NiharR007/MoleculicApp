use anyhow::Result;
use tokio_postgres::{Client, NoTls};

use crate::config::Config;

/// Obtain a connected `tokio_postgres::Client` and spawn the connection task.
pub async fn get_client() -> Result<Client> {
    let cfg = Config::from_env();
    let (client, connection) = tokio_postgres::connect(&cfg.db_url, NoTls).await?;
    // Drive the connection on a background task
    tokio::spawn(async move {
        if let Err(e) = connection.await {
            eprintln!("connection error: {e}");
        }
    });
    // Ensure required extensions and run digital twin schema migration
    run_digital_twin_schema_migration(&client).await?;

    Ok(client)
}

/// Run the digital twin schema migration (objects/events/segments/embeddings/summaries)
async fn run_digital_twin_schema_migration(client: &Client) -> Result<()> {
    println!("Running digital twin schema migration...");

    client
        .batch_execute(
            "\
        CREATE EXTENSION IF NOT EXISTS \"uuid-ossp\";\n\
        CREATE EXTENSION IF NOT EXISTS vector;\n\
        CREATE EXTENSION IF NOT EXISTS pg_trgm;\n\
\
        CREATE TABLE IF NOT EXISTS objects (\n\
            object_id UUID PRIMARY KEY,\n\
            owner_id UUID NOT NULL,\n\
            provider TEXT NOT NULL,\n\
            object_type TEXT NOT NULL,\n\
            external_id TEXT,\n\
            title TEXT,\n\
            created_at TIMESTAMPTZ,\n\
            updated_at TIMESTAMPTZ,\n\
            raw_meta JSONB NOT NULL DEFAULT '{}'::jsonb\n\
        );\n\
\
        CREATE INDEX IF NOT EXISTS objects_provider_type_idx ON objects(provider, object_type);\n\
        CREATE INDEX IF NOT EXISTS objects_external_id_idx ON objects(provider, external_id);\n\
        CREATE UNIQUE INDEX IF NOT EXISTS objects_provider_external_id_uidx\n\
            ON objects(provider, external_id) WHERE external_id IS NOT NULL;\n\
        CREATE INDEX IF NOT EXISTS objects_owner_idx ON objects(owner_id);\n\
        CREATE INDEX IF NOT EXISTS objects_title_trgm_idx\n\
            ON objects USING GIN (title gin_trgm_ops);\n\
\
        CREATE TABLE IF NOT EXISTS events (\n\
            event_id UUID PRIMARY KEY,\n\
            object_id UUID NOT NULL REFERENCES objects(object_id) ON DELETE CASCADE,\n\
            event_type TEXT NOT NULL,\n\
            actor_type TEXT,\n\
            actor_id TEXT,\n\
            position INT NOT NULL,\n\
            parent_event_id UUID,\n\
            created_at TIMESTAMPTZ,\n\
            text TEXT NOT NULL,\n\
            raw_event JSONB NOT NULL,\n\
            text_fts TSVECTOR GENERATED ALWAYS AS\n\
                (to_tsvector('english', coalesce(text,''))) STORED\n\
        );\n\
\
        CREATE INDEX IF NOT EXISTS events_object_pos_idx ON events(object_id, position);\n\
        CREATE INDEX IF NOT EXISTS events_type_idx ON events(event_type);\n\
        CREATE INDEX IF NOT EXISTS events_text_fts_gin\n\
            ON events USING GIN(text_fts);\n\
\
        CREATE TABLE IF NOT EXISTS segments (\n\
            segment_id BIGSERIAL PRIMARY KEY,\n\
            object_id UUID NOT NULL REFERENCES objects(object_id) ON DELETE CASCADE,\n\
            segment_type TEXT NOT NULL,\n\
            start_event_id UUID,\n\
            end_event_id UUID,\n\
            position INT NOT NULL,\n\
            text TEXT NOT NULL,\n\
            created_at TIMESTAMPTZ NOT NULL DEFAULT now(),\n\
            text_fts TSVECTOR GENERATED ALWAYS AS\n\
                (to_tsvector('english', coalesce(text,''))) STORED\n\
        );\n\
\
        CREATE INDEX IF NOT EXISTS segments_object_pos_idx ON segments(object_id, position);\n\
        CREATE INDEX IF NOT EXISTS segments_type_idx ON segments(segment_type);\n\
        CREATE INDEX IF NOT EXISTS segments_text_fts_gin\n\
            ON segments USING GIN(text_fts);\n\
\
        CREATE TABLE IF NOT EXISTS segment_embeddings (\n\
            segment_id BIGINT NOT NULL REFERENCES segments(segment_id) ON DELETE CASCADE,\n\
            model_name TEXT NOT NULL,\n\
            embedding VECTOR(768) NOT NULL,\n\
            created_at TIMESTAMPTZ NOT NULL DEFAULT now(),\n\
            PRIMARY KEY (segment_id, model_name)\n\
        );\n\
\
        CREATE INDEX IF NOT EXISTS segment_embeddings_hnsw\n\
            ON segment_embeddings USING hnsw (embedding vector_cosine_ops)\n\
            WITH (m = 16, ef_construction = 64);\n\
        CREATE INDEX IF NOT EXISTS segment_embeddings_model_idx\n\
            ON segment_embeddings(model_name);\n\
\
        CREATE TABLE IF NOT EXISTS object_summaries (\n\
            object_id UUID PRIMARY KEY REFERENCES objects(object_id) ON DELETE CASCADE,\n\
            summary_short TEXT NOT NULL,\n\
            summary_long TEXT,\n\
            summary_embedding VECTOR(768),\n\
            updated_at TIMESTAMPTZ NOT NULL DEFAULT now()\n\
        );\n\
\
        CREATE INDEX IF NOT EXISTS object_summaries_embedding_hnsw\n\
            ON object_summaries USING hnsw (summary_embedding vector_cosine_ops);\n\
        "
        )
        .await?;

    println!("Digital twin schema migration completed successfully");
    Ok(())
}

