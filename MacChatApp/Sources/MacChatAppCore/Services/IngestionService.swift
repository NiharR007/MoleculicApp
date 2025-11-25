import Foundation

@MainActor
class IngestionService: ObservableObject {
    @Published var isIngesting = false
    @Published var statusMessage: String?
    @Published var isError = false
    @Published var totalConversations: Int = 0
    @Published var totalSegments: Int = 0
    
    private let apiBaseUrl = "http://localhost:3000"
    
    func importFile(at sourceUrl: URL) async {
        isIngesting = true
        statusMessage = "Copying file..."
        isError = false
        totalConversations = 0
        totalSegments = 0
        
        // Access security-scoped resource
        guard sourceUrl.startAccessingSecurityScopedResource() else {
            isIngesting = false
            statusMessage = "Error: Cannot access file"
            isError = true
            return
        }
        
        defer {
            sourceUrl.stopAccessingSecurityScopedResource()
        }
        
        do {
            // 1. Copy file to Application Support Data directory
            let fileManager = FileManager.default
            
            // Get Application Support directory
            guard let appSupportUrl = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                throw NSError(domain: "App", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not find Application Support directory"])
            }
            
            let moleculicDataUrl = appSupportUrl.appendingPathComponent("Moleculic/Data")
            let destinationUrl = moleculicDataUrl.appendingPathComponent("conversations.json")
            
            // Create directory if needed
            try fileManager.createDirectory(at: moleculicDataUrl, withIntermediateDirectories: true)
            
            // Remove existing file if present
            if fileManager.fileExists(atPath: destinationUrl.path) {
                try fileManager.removeItem(at: destinationUrl)
            }
            
            try fileManager.copyItem(at: sourceUrl, to: destinationUrl)
            
            statusMessage = "Ingesting data..."
            
            // 2. Trigger Ingestion
            try await triggerIngestion()
            
            statusMessage = "Triggering embedding (runs in background)..."
            
            // 3. Trigger Embedding (fire and forget - don't wait)
            Task.detached {
                try? await self.triggerEmbedding()
            }
            
            isIngesting = false
            statusMessage = "Import successful! \(totalConversations) conversations → \(totalSegments) segments"
            
        } catch {
            isIngesting = false
            statusMessage = "Error: \(error.localizedDescription)"
            isError = true
        }
    }
    
    private func triggerIngestion() async throws {
        let url = URL(string: "\(apiBaseUrl)/ingest/chatgpt/conversations")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw NSError(domain: "API", code: 2, userInfo: [NSLocalizedDescriptionKey: "Ingestion failed"])
        }
        
        // Parse response to get statistics
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            totalConversations = json["total_processed"] as? Int ?? 0
            totalSegments = json["total_inserted"] as? Int ?? 0
        }
    }
    
    private func triggerEmbedding() async throws {
        let url = URL(string: "\(apiBaseUrl)/ingest/segments/embed")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        
        // Fire and forget - just trigger it, don't wait for completion
        // The embedding runs in the background on the server
        let _ = try? await URLSession.shared.data(for: request)
    }
}
