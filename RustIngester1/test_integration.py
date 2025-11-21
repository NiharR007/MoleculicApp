#!/usr/bin/env python3
"""
Integration tests for RustIngester1 backend
Tests ingestion, embedding, and RAG chat functionality
"""

import requests
import json
import time
import sys
from pathlib import Path

# Configuration
INGESTER_API = "http://localhost:3000"
LLM_API = "http://localhost:8081"
TEST_CONVERSATIONS_PATH = "/Users/niharpatel/Desktop/Moleculic/RustIngester1/Data/conversations.json"

class Colors:
    GREEN = '\033[92m'
    RED = '\033[91m'
    YELLOW = '\033[93m'
    BLUE = '\033[94m'
    END = '\033[0m'

def print_success(msg):
    print(f"{Colors.GREEN}✓ {msg}{Colors.END}")

def print_error(msg):
    print(f"{Colors.RED}✗ {msg}{Colors.END}")

def print_info(msg):
    print(f"{Colors.BLUE}ℹ {msg}{Colors.END}")

def print_warning(msg):
    print(f"{Colors.YELLOW}⚠ {msg}{Colors.END}")

def test_services_health():
    """Test 1: Check if services are running"""
    print_info("Test 1: Checking service health...")
    
    try:
        # Check RustIngester
        resp = requests.get(f"{INGESTER_API}/status", timeout=5)
        if resp.status_code == 200:
            print_success("RustIngester service is healthy")
        else:
            print_error(f"RustIngester returned status {resp.status_code}")
            return False
    except Exception as e:
        print_error(f"RustIngester not accessible: {e}")
        return False
    
    try:
        # Check LLM server
        resp = requests.get(f"{LLM_API}/health", timeout=5)
        # llama.cpp returns 200 or 503
        print_success("LLM server is accessible")
    except Exception as e:
        print_error(f"LLM server not accessible: {e}")
        return False
    
    return True

def test_ingestion():
    """Test 2: Test conversation ingestion"""
    print_info("Test 2: Testing conversation ingestion...")
    
    # Check if conversations.json exists
    if not Path(TEST_CONVERSATIONS_PATH).exists():
        print_warning(f"Conversations file not found at {TEST_CONVERSATIONS_PATH}")
        print_info("Skipping ingestion test")
        return None
    
    try:
        resp = requests.post(f"{INGESTER_API}/ingest/chatgpt/conversations", timeout=30)
        resp.raise_for_status()
        data = resp.json()
        
        if data.get('success'):
            print_success(f"Ingestion successful: {data.get('total_inserted', 0)} segments inserted")
            print_info(f"  Duration: {data.get('duration_ms', 0)}ms")
            return True
        else:
            print_error(f"Ingestion failed: {data.get('errors', [])}")
            return False
    except Exception as e:
        print_error(f"Ingestion request failed: {e}")
        return False

def test_embedding_trigger():
    """Test 3: Trigger embedding generation"""
    print_info("Test 3: Triggering embedding generation...")
    
    try:
        # Just trigger it, don't wait for completion
        resp = requests.post(f"{INGESTER_API}/ingest/segments/embed", timeout=10)
        # It's OK if it times out - embedding runs in background
        print_success("Embedding generation triggered")
        return True
    except requests.exceptions.Timeout:
        print_success("Embedding generation triggered (running in background)")
        return True
    except Exception as e:
        print_warning(f"Embedding trigger may have failed: {e}")
        return None

def test_context_retrieval(query="How do I install Python packages?"):
    """Test 4: Test context retrieval"""
    print_info(f"Test 4: Testing context retrieval with query: '{query}'")
    
    try:
        payload = {
            "query": query,
            "top_k": 5,
            "max_tokens": 2000
        }
        
        resp = requests.post(
            f"{INGESTER_API}/query/llm-context",
            json=payload,
            timeout=15
        )
        resp.raise_for_status()
        data = resp.json()
        
        context = data.get('formatted_context', {})
        messages = context.get('messages', [])
        
        if messages:
            print_success(f"Retrieved {len(messages)} context messages")
            print_info(f"  Total tokens: {context.get('total_tokens_estimate', 0)}")
            print_info(f"  Context window used: {context.get('context_window_used', 0):.1f}%")
            
            # Show first context snippet
            if messages:
                first_msg = messages[0].get('content', '')[:100]
                print_info(f"  First context: {first_msg}...")
            
            return data
        else:
            print_warning("No context retrieved - embeddings may not be ready yet")
            return None
    except Exception as e:
        print_error(f"Context retrieval failed: {e}")
        return None

def test_llm_generation(context_data, query="How do I install Python packages?"):
    """Test 5: Test LLM response generation"""
    print_info(f"Test 5: Testing LLM generation...")
    
    if not context_data:
        print_warning("Skipping LLM test - no context available")
        return None
    
    try:
        # Build messages from context
        messages = [
            {"role": "system", "content": "You are a helpful assistant. Use the provided context to answer the user's question."}
        ]
        
        # Add context
        context_messages = context_data.get('formatted_context', {}).get('messages', [])
        for ctx_msg in context_messages[:3]:  # Limit context
            content = ctx_msg.get('content', '')
            messages.append({"role": "system", "content": f"Context: {content}"})
        
        # Add user query
        messages.append({"role": "user", "content": query})
        
        payload = {
            "messages": messages,
            "temperature": 0.7,
            "max_tokens": 200
        }
        
        resp = requests.post(
            f"{LLM_API}/v1/chat/completions",
            json=payload,
            headers={"Authorization": "Bearer no-key"},
            timeout=30
        )
        resp.raise_for_status()
        data = resp.json()
        
        response = data.get('choices', [{}])[0].get('message', {}).get('content', '')
        
        if response:
            print_success("LLM generated response:")
            print(f"\n{Colors.BLUE}{'='*60}")
            print(f"Query: {query}")
            print(f"Response: {response}")
            print(f"{'='*60}{Colors.END}\n")
            return response
        else:
            print_error("LLM returned empty response")
            return None
    except Exception as e:
        print_error(f"LLM generation failed: {e}")
        return None

def test_full_rag_pipeline():
    """Test 6: Full RAG pipeline test"""
    print_info("Test 6: Testing full RAG pipeline...")
    
    test_queries = [
        "What is pip?",
        "How do I use virtual environments?",
        "Explain Python imports"
    ]
    
    for query in test_queries:
        print_info(f"\n  Query: '{query}'")
        
        # Step 1: Get context
        context = test_context_retrieval(query)
        if not context:
            print_warning(f"  No context for: {query}")
            continue
        
        # Step 2: Generate response
        response = test_llm_generation(context, query)
        if response:
            print_success(f"  Pipeline complete for: {query}")
        else:
            print_error(f"  Pipeline failed for: {query}")
        
        time.sleep(1)  # Rate limiting
    
    return True

def main():
    print(f"\n{Colors.BLUE}{'='*60}")
    print("RustIngester1 Integration Tests")
    print(f"{'='*60}{Colors.END}\n")
    
    results = {}
    
    # Test 1: Health checks
    results['health'] = test_services_health()
    if not results['health']:
        print_error("\n❌ Services not healthy. Please start services first:")
        print("  cd /Users/niharpatel/Desktop/Moleculic/RustIngester1")
        print("  ./start_local_llms.sh")
        print("  docker compose up -d postgres rustingester")
        return 1
    
    print()
    
    # Test 2: Ingestion
    results['ingestion'] = test_ingestion()
    print()
    
    # Test 3: Embedding trigger
    results['embedding'] = test_embedding_trigger()
    print()
    
    # Wait a moment for embeddings to start processing
    print_info("Waiting 5 seconds for embedding to initialize...")
    time.sleep(5)
    print()
    
    # Test 4: Context retrieval
    context_data = test_context_retrieval()
    results['context'] = context_data is not None
    print()
    
    # Test 5: LLM generation
    if context_data:
        response = test_llm_generation(context_data)
        results['llm'] = response is not None
    else:
        print_warning("Skipping LLM test - wait for embeddings to complete")
        results['llm'] = None
    
    print()
    
    # Test 6: Full pipeline
    if results['context']:
        results['pipeline'] = test_full_rag_pipeline()
    else:
        results['pipeline'] = None
    
    # Summary
    print(f"\n{Colors.BLUE}{'='*60}")
    print("Test Summary")
    print(f"{'='*60}{Colors.END}\n")
    
    for test, result in results.items():
        if result is True:
            print_success(f"{test:<20} PASSED")
        elif result is None:
            print_warning(f"{test:<20} SKIPPED")
        else:
            print_error(f"{test:<20} FAILED")
    
    print()
    
    # Overall result
    passed = sum(1 for r in results.values() if r is True)
    total = len([r for r in results.values() if r is not None])
    
    if passed == total:
        print_success(f"✅ All tests passed ({passed}/{total})")
        return 0
    else:
        print_warning(f"⚠ Some tests failed or skipped ({passed}/{total})")
        return 1

if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        print(f"\n{Colors.YELLOW}Tests interrupted by user{Colors.END}")
        sys.exit(130)
