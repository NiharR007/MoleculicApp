import SwiftUI

public struct ContentView: View {
    @State private var selectedTab = 0
    @StateObject private var chatViewModel = ChatViewModel()
    
    // Docker State
    private let dockerMissing = ProcessInfo.processInfo.environment["MOLECULIC_DOCKER_MISSING"] != nil
    private let dockerNotRunning = ProcessInfo.processInfo.environment["MOLECULIC_DOCKER_NOT_RUNNING"] != nil
    
    public init() {}
    
    public var body: some View {
        if dockerMissing || dockerNotRunning {
            DockerSetupView(isMissing: dockerMissing)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.moleculicDarkBg)
        } else {
            NavigationSplitView {
                List(selection: $selectedTab) {
                    Label("Simple Chat", systemImage: "message.fill")
                        .tag(0)
                    Label("Settings", systemImage: "gear")
                        .tag(2)
                }
                .scrollContentBackground(.hidden)
                .background(Color.moleculicSidebarBg)
                .navigationSplitViewColumnWidth(min: 200, ideal: 200)
            } detail: {
                if selectedTab == 0 {
                    ChatView(chatViewModel: chatViewModel)
                } else {
                    SettingsView()
                }
            }
        }
    }
}

struct AnimationDemoView: View {
    @State private var selectedStyle: Moleculic3DView.AnimationStyle = .rotation
    
    var body: some View {
        ZStack {
            // Background Animation
            Moleculic3DView(animationStyle: selectedStyle)
                .edgesIgnoringSafeArea(.all)
            
            // Controls Overlay
            VStack {
                Spacer()
                VStack(spacing: 12) {
                    Text("Animation Style")
                        .font(.headline)
                        .foregroundColor(.white)
                    
                    Picker("Style", selection: $selectedStyle) {
                        ForEach(Moleculic3DView.AnimationStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 400)
                }
                .padding()
                .background(.ultraThinMaterial)
                .cornerRadius(16)
                .padding(.bottom, 40)
            }
        }
    }
}

struct ChatView: View {
    @ObservedObject var chatViewModel: ChatViewModel
    @State private var inputText = ""
    @FocusState private var isFocused: Bool
    
    var body: some View {
        ZStack {
            Color.moleculicDarkBg
                .ignoresSafeArea()
            
            VStack(spacing: 0) {
                if chatViewModel.messages.isEmpty {
                    // Welcome View with Centered Input
                    VStack {
                        Spacer()
                        WelcomeView()
                        
                        // Centered Input Box for Empty State
                        InputBox(text: $inputText, isGenerating: chatViewModel.isGenerating, onSend: sendMessage)
                            .padding(.horizontal, 40)
                            .padding(.bottom, 100)
                            .frame(maxWidth: 700)
                        
                        Spacer()
                    }
                } else {
                    // Chat History
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 24) { // Increased spacing for cleaner look
                                ForEach(chatViewModel.messages) { message in
                                    MessageBubble(message: message)
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 24)
                        }
                        .onChange(of: chatViewModel.messages.count) { oldValue, newValue in
                            if let lastId = chatViewModel.messages.last?.id {
                                withAnimation {
                                    proxy.scrollTo(lastId, anchor: .bottom)
                                }
                            }
                        }
                    }
                    
                    // Bottom Input Bar
                    VStack(spacing: 0) {
                        Divider()
                            .overlay(Color.moleculicSurfaceHighlight)
                        
                        InputBox(text: $inputText, isGenerating: chatViewModel.isGenerating, onSend: sendMessage)
                            .padding(20)
                            .background(Color.moleculicDarkBg.opacity(0.95))
                    }
                }
            }
        }
    }
    
    private func sendMessage() {
        guard !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let text = inputText
        inputText = ""
        Task {
            await chatViewModel.sendMessage(text)
        }
    }
}

// Reusable Input Box Component
struct InputBox: View {
    @Binding var text: String
    var isGenerating: Bool
    var onSend: () -> Void
    
    @State private var inputHeight: CGFloat = 40
    
    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            MacTextEditor(
                text: $text,
                height: $inputHeight,
                onSubmit: onSend,
                isDisabled: isGenerating
            )
            .frame(height: inputHeight)
            .padding(12)
        }
        .background(Color.moleculicPanelBg)
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.moleculicSurfaceHighlight, lineWidth: 1)
        )
        .overlay(
            HStack {
                Spacer()
                Button(action: onSend) {
                    Image(systemName: isGenerating ? "hourglass" : "arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(text.isEmpty || isGenerating ? .gray : .white)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(text.isEmpty || isGenerating ? Color.clear : Color.moleculicBlue.opacity(0.8))
                        )
                }
                .buttonStyle(.plain)
                .disabled(text.isEmpty || isGenerating)
                .padding(8)
            }
        )
    }
}

import MarkdownUI

struct MessageBubble: View {
    let message: ChatMessage
    
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if message.isUser {
                Spacer()
                Text(message.content)
                    .font(.moleculicBody)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.moleculicPanelBg) // Neutral background
                    .foregroundColor(.white) // White text
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .textSelection(.enabled)
            } else {
                // Bot Icon (Minimal)
                Image(systemName: "sparkles")
                    .font(.system(size: 16))
                    .foregroundStyle(LinearGradient(colors: [.moleculicBlue, .moleculicPurple], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .padding(.top, 4)
                    .opacity(0.8)
                
                VStack(alignment: .leading, spacing: 8) {
                    Markdown(message.content)
                        .markdownTheme(.moleculic)
                        .font(.moleculicBody)
                        .textSelection(.enabled)
                    
                    if !message.sources.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "link")
                                .font(.caption)
                            Text("Sources: \(message.sources.joined(separator: ", "))")
                                .font(.moleculicCaption)
                        }
                        .foregroundColor(.secondary)
                        .padding(.top, 4)
                    }
                }
                Spacer()
            }
        }
    }
}

// Native NSTextView wrapper for reliable keyboard input
struct MacTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var onSubmit: () -> Void
    var isDisabled: Bool
    
    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        let textView = NSTextView()
        
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.font = .systemFont(ofSize: 14)
        textView.textColor = .labelColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        
        context.coordinator.textView = textView
        
        return scrollView
    }
    
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        
        if textView.string != text {
            textView.string = text
        }
        
        textView.isEditable = !isDisabled
        
        // Recalculate height
        context.coordinator.recalculateHeight(textView)
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    @MainActor
    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacTextEditor
        weak var textView: NSTextView?
        
        init(_ parent: MacTextEditor) {
            self.parent = parent
        }
        
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            self.parent.text = textView.string
            recalculateHeight(textView)
        }
        
        func recalculateHeight(_ textView: NSTextView) {
            guard let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else { return }
            
            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let newHeight = max(40, usedRect.height + 10) // Min height 40
            
            if abs(parent.height - newHeight) > 1 {
                self.parent.height = newHeight
            }
        }
        
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if let event = NSApp.currentEvent, event.modifierFlags.contains(.shift) {
                    return false // Allow default behavior (newline)
                }
                self.parent.onSubmit()
                return true
            }
            return false
        }
    }
}

struct SettingsView: View {
    @StateObject private var ingestionService = IngestionService()
    @State private var isImporting = false
    @State private var isDraggingOver = false
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Data Import")
                .font(.moleculicDisplay)
                .fontWeight(.bold)
                .foregroundColor(.white.opacity(0.9))
            
            // Drop zone
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(isDraggingOver ? Color.white.opacity(0.05) : Color.black.opacity(0.2))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(style: StrokeStyle(lineWidth: 1, dash: [8]))
                            .foregroundColor(isDraggingOver ? .white.opacity(0.5) : .white.opacity(0.1))
                    )
                
                VStack(spacing: 12) {
                    Image(systemName: isDraggingOver ? "arrow.down.doc.fill" : "square.and.arrow.down")
                        .font(.system(size: 32))
                        .foregroundColor(.white.opacity(0.5))
                    
                    Text(isDraggingOver ? "Drop file here" : "Import Conversations")
                        .font(.moleculicTitle)
                        .foregroundColor(.white.opacity(0.8))
                    
                    Text("Drag and drop or click to browse")
                        .font(.moleculicBody)
                        .foregroundColor(.white.opacity(0.4))
                    
                    Button("Browse Files") {
                        isImporting = true
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(8)
                    .foregroundColor(.white.opacity(0.8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )
                    .disabled(ingestionService.isIngesting)
                }
                .padding(24)
            }
            .frame(maxWidth: 400, minHeight: 200)
            .onDrop(of: ["public.file-url"], isTargeted: $isDraggingOver) { providers in
                handleDrop(providers: providers)
            }
            .fileImporter(
                isPresented: $isImporting,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result: result)
            }
            
            // Status section
            if ingestionService.isIngesting || ingestionService.statusMessage != nil {
                VStack(spacing: 12) {
                    Divider()
                        .overlay(Color.white.opacity(0.1))
                        .padding(.vertical, 8)
                    
                    if ingestionService.isIngesting {
                        HStack(spacing: 12) {
                            ProgressView()
                                .scaleEffect(0.8)
                                .colorScheme(.dark)
                            Text(ingestionService.statusMessage ?? "Processing...")
                                .font(.moleculicBody)
                                .foregroundColor(.white.opacity(0.7))
                        }
                    } else if let status = ingestionService.statusMessage {
                        HStack(spacing: 8) {
                            Image(systemName: ingestionService.isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundColor(ingestionService.isError ? .red.opacity(0.8) : .white.opacity(0.6))
                                .font(.title3)
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text(status)
                                    .font(.moleculicBody)
                                    .foregroundColor(ingestionService.isError ? .red.opacity(0.8) : .white.opacity(0.8))
                                
                                if !ingestionService.isError && ingestionService.totalSegments > 0 {
                                    Text("Embeddings are being generated in the background")
                                        .font(.moleculicCaption)
                                        .foregroundColor(.white.opacity(0.4))
                                }
                            }
                        }
                        .padding()
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(ingestionService.isError ? Color.red.opacity(0.05) : Color.white.opacity(0.05))
                        )
                    }
                }
                .frame(maxWidth: 400)
            }
            
            Spacer()
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        
        provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { (urlData, error) in
            guard let urlData = urlData as? Data,
                  let url = URL(dataRepresentation: urlData, relativeTo: nil),
                  url.pathExtension == "json" else {
                return
            }
            
            Task { @MainActor in
                await ingestionService.importFile(at: url)
            }
        }
        return true
    }
    
    private func handleFileImport(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            if let url = urls.first {
                Task {
                    await ingestionService.importFile(at: url)
                }
            }
        case .failure(let error):
            print("Import failed: \(error.localizedDescription)")
        }
    }
}

#Preview {
    ContentView()
}


