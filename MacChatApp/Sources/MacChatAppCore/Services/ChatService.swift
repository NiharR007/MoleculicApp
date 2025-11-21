import Foundation

struct ChatMessage: Identifiable {
    let id: UUID
    let content: String
    let isUser: Bool
    let sources: [String]
    
    init(id: UUID = UUID(), content: String, isUser: Bool, sources: [String]) {
        self.id = id
        self.content = content
        self.isUser = isUser
        self.sources = sources
    }
}

@MainActor
class ChatViewModel: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var isGenerating = false
    
    private let apiBaseUrl = "http://localhost:3000"
    private let llmBaseUrl = "http://localhost:8081"
    

    
    // MARK: - Context Retrieval
    
    private struct ContextQueryRequest: Encodable {
        let query: String
        let top_k: Int
        let max_tokens: Int
    }
    
    private struct ContextQueryResponse: Decodable {
        let formatted_context: FormattedContext
    }
    
    private struct FormattedContext: Decodable {
        let messages: [ContextMessage]
    }
    
    private struct ContextMessage: Decodable {
        let role: String
        let content: String
    }
    
    private func retrieveContext(query: String) async throws -> ContextQueryResponse {
        let url = URL(string: "\(apiBaseUrl)/query/llm-context")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let payload = ContextQueryRequest(query: query, top_k: 5, max_tokens: 2000)
        request.httpBody = try JSONEncoder().encode(payload)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw NSError(domain: "API", code: 1, userInfo: [NSLocalizedDescriptionKey: "Context retrieval failed"])
        }
        
        return try JSONDecoder().decode(ContextQueryResponse.self, from: data)
    }
    
    // MARK: - LLM Generation
    
    private struct ChatCompletionRequest: Encodable {
        let messages: [LLMMessage]
        let temperature: Float
        let stream: Bool
    }
    
    private struct LLMMessage: Codable {
        let role: String
        let content: String
    }
    
    private struct StreamChatCompletionResponse: Decodable {
        let choices: [StreamChoice]
    }
    
    private struct StreamChoice: Decodable {
        let delta: Delta
    }
    
    private struct Delta: Decodable {
        let content: String?
    }
    
    private func streamResponse(query: String, context: ContextQueryResponse) async throws -> AsyncThrowingStream<String, Error> {
        let url = URL(string: "\(llmBaseUrl)/v1/chat/completions")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer no-key", forHTTPHeaderField: "Authorization")
        
        // Construct messages: System + Context + User Query
        var messages: [LLMMessage] = [
            LLMMessage(role: "system", content: "You are a helpful assistant. Use the provided context to answer the user's question.")
        ]
        
        // Add context messages
        for ctxMsg in context.formatted_context.messages {
            messages.append(LLMMessage(role: "system", content: "Context: \(ctxMsg.content)"))
        }
        
        // Add current user query
        messages.append(LLMMessage(role: "user", content: query))
        
        let payload = ChatCompletionRequest(messages: messages, temperature: 0.7, stream: true)
        request.httpBody = try JSONEncoder().encode(payload)
        
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw NSError(domain: "API", code: 2, userInfo: [NSLocalizedDescriptionKey: "LLM generation failed"])
        }
        
        return AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await line in bytes.lines {
                        if line.hasPrefix("data: ") {
                            let data = line.dropFirst(6)
                            if data == "[DONE]" {
                                continuation.finish()
                                return
                            }
                            
                            if let jsonData = data.data(using: .utf8),
                               let response = try? JSONDecoder().decode(StreamChatCompletionResponse.self, from: jsonData),
                               let content = response.choices.first?.delta.content {
                                continuation.yield(content)
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
    
    func sendMessage(_ text: String) async {
        let userMsg = ChatMessage(content: text, isUser: true, sources: [])
        await MainActor.run { 
            messages.append(userMsg)
            isGenerating = true
        }
        
        do {
            // 1. Retrieve Context
            let context = try await retrieveContext(query: text)
            
            // 2. Prepare empty bot message
            let sources = context.formatted_context.messages.map { $0.content.prefix(50) + "..." }
            let botMsgId = UUID()
            let initialBotMsg = ChatMessage(id: botMsgId, content: "", isUser: false, sources: sources.map(String.init))
            
            await MainActor.run {
                messages.append(initialBotMsg)
            }
            
            // 3. Stream Response
            var fullContent = ""
            let stream = try await streamResponse(query: text, context: context)
            
            for try await chunk in stream {
                fullContent += chunk
                await MainActor.run {
                    if let index = messages.firstIndex(where: { $0.id == botMsgId }) {
                        messages[index] = ChatMessage(id: botMsgId, content: fullContent, isUser: false, sources: sources.map(String.init))
                    }
                }
            }
            
            await MainActor.run {
                isGenerating = false
            }
            
        } catch {
            await MainActor.run {
                messages.append(ChatMessage(content: "Error: \(error.localizedDescription)", isUser: false, sources: []))
                isGenerating = false
            }
        }
    }
}
