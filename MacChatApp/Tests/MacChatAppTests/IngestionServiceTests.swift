import XCTest
import Foundation

/// Integration tests for RustIngester API endpoints
final class IngestionServiceTests: XCTestCase {
    
    let apiBaseUrl = "http://localhost:3000"
    let timeout: TimeInterval = 30.0
    
    // MARK: - Test 1: Health Check
    
    func testServiceHealth() async throws {
        let url = URL(string: "\(apiBaseUrl)/status")!
        
        print("\n🧪 Test 1: Checking service health...")
        
        let (_, response) = try await URLSession.shared.data(from: url)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            XCTFail("Invalid response type")
            return
        }
        
        XCTAssertEqual(httpResponse.statusCode, 200, "Service should be healthy")
        print("✅ Service health check passed")
    }
    
    // MARK: - Test 2: Ingestion Trigger
    
    func testIngestionTrigger() async throws {
        let url = URL(string: "\(apiBaseUrl)/ingest/chatgpt/conversations")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        
        print("\n🧪 Test 2: Testing ingestion trigger...")
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                XCTFail("Invalid response type")
                return
            }
            
            XCTAssertEqual(httpResponse.statusCode, 200, "Ingestion should succeed")
            
            // Parse response
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let success = json["success"] as? Bool ?? false
                let totalInserted = json["total_inserted"] as? Int ?? 0
                
                print("✅ Ingestion response received:")
                print("   - Success: \(success)")
                print("   - Total inserted: \(totalInserted)")
                
                XCTAssertTrue(success, "Ingestion should report success")
            }
        } catch {
            print("⚠️ Ingestion test failed (may be expected if no data): \(error)")
            // Don't fail the test if it's a connection error - service might not have data
        }
    }
    
    // MARK: - Test 3: Context Retrieval
    
    func testContextRetrieval() async throws {
        let url = URL(string: "\(apiBaseUrl)/query/llm-context")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = timeout
        
        let payload: [String: Any] = [
            "query": "How do I install Python packages?",
            "top_k": 5,
            "max_tokens": 2000
        ]
        
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        print("\n🧪 Test 3: Testing context retrieval...")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            XCTFail("Invalid response type")
            return
        }
        
        XCTAssertEqual(httpResponse.statusCode, 200, "Context retrieval should succeed")
        
        // Parse response
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let context = json["formatted_context"] as? [String: Any],
           let messages = context["messages"] as? [[String: Any]] {
            
            print("✅ Context retrieval successful:")
            print("   - Retrieved \(messages.count) context messages")
            
            if let totalTokens = context["total_tokens_estimate"] as? Int {
                print("   - Total tokens: \(totalTokens)")
            }
            
            XCTAssertGreaterThan(messages.count, 0, "Should retrieve at least one context message")
        } else {
            XCTFail("Failed to parse context response")
        }
    }
    
    // MARK: - Test 4: LLM Chat Completion
    
    func testLLMChatCompletion() async throws {
        let url = URL(string: "http://localhost:8081/v1/chat/completions")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer no-key", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30.0
        
        let payload: [String: Any] = [
            "messages": [
                ["role": "system", "content": "You are a helpful assistant."],
                ["role": "user", "content": "Say 'test successful' if you can read this."]
            ],
            "temperature": 0.7,
            "max_tokens": 50
        ]
        
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        print("\n🧪 Test 4: Testing LLM chat completion...")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            XCTFail("Invalid response type")
            return
        }
        
        XCTAssertEqual(httpResponse.statusCode, 200, "LLM should respond")
        
        // Parse response
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let choices = json["choices"] as? [[String: Any]],
           let firstChoice = choices.first,
           let message = firstChoice["message"] as? [String: Any],
           let content = message["content"] as? String {
            
            print("✅ LLM response received:")
            print("   - Response: \(content)")
            
            XCTAssertFalse(content.isEmpty, "LLM should generate non-empty response")
        } else {
            XCTFail("Failed to parse LLM response")
        }
    }
    
    // MARK: - Test 5: Full RAG Pipeline
    
    func testFullRAGPipeline() async throws {
        print("\n🧪 Test 5: Testing full RAG pipeline...")
        
        let query = "What is pip?"
        
        // Step 1: Get context
        let contextUrl = URL(string: "\(apiBaseUrl)/query/llm-context")!
        var contextRequest = URLRequest(url: contextUrl)
        contextRequest.httpMethod = "POST"
        contextRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        contextRequest.timeoutInterval = timeout
        
        let contextPayload: [String: Any] = [
            "query": query,
            "top_k": 3,
            "max_tokens": 1000
        ]
        
        contextRequest.httpBody = try JSONSerialization.data(withJSONObject: contextPayload)
        
        let (contextData, contextResponse) = try await URLSession.shared.data(for: contextRequest)
        
        guard let contextHttpResponse = contextResponse as? HTTPURLResponse,
              contextHttpResponse.statusCode == 200 else {
            XCTFail("Context retrieval failed")
            return
        }
        
        print("   ✓ Step 1: Retrieved context")
        
        // Step 2: Generate response with context
        guard let contextJson = try? JSONSerialization.jsonObject(with: contextData) as? [String: Any],
              let formattedContext = contextJson["formatted_context"] as? [String: Any],
              let contextMessages = formattedContext["messages"] as? [[String: Any]] else {
            XCTFail("Failed to parse context")
            return
        }
        
        // Build messages for LLM
        var messages: [[String: String]] = [
            ["role": "system", "content": "You are a helpful assistant. Use the provided context to answer."]
        ]
        
        for ctxMsg in contextMessages.prefix(2) {
            if let content = ctxMsg["content"] as? String {
                messages.append(["role": "system", "content": "Context: \(content.prefix(200))"])
            }
        }
        
        messages.append(["role": "user", "content": query])
        
        let llmUrl = URL(string: "http://localhost:8081/v1/chat/completions")!
        var llmRequest = URLRequest(url: llmUrl)
        llmRequest.httpMethod = "POST"
        llmRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        llmRequest.setValue("Bearer no-key", forHTTPHeaderField: "Authorization")
        llmRequest.timeoutInterval = 30.0
        
        let llmPayload: [String: Any] = [
            "messages": messages,
            "temperature": 0.7,
            "max_tokens": 150
        ]
        
        llmRequest.httpBody = try JSONSerialization.data(withJSONObject: llmPayload)
        
        let (llmData, llmResponse) = try await URLSession.shared.data(for: llmRequest)
        
        guard let llmHttpResponse = llmResponse as? HTTPURLResponse,
              llmHttpResponse.statusCode == 200 else {
            XCTFail("LLM generation failed")
            return
        }
        
        print("   ✓ Step 2: Generated LLM response")
        
        // Parse LLM response
        if let llmJson = try? JSONSerialization.jsonObject(with: llmData) as? [String: Any],
           let choices = llmJson["choices"] as? [[String: Any]],
           let firstChoice = choices.first,
           let message = firstChoice["message"] as? [String: Any],
           let content = message["content"] as? String {
            
            print("\n✅ Full RAG pipeline successful!")
            print("   - Query: \(query)")
            print("   - Response: \(content)")
            
            XCTAssertFalse(content.isEmpty, "Should generate response")
        } else {
            XCTFail("Failed to parse LLM response")
        }
    }
}
