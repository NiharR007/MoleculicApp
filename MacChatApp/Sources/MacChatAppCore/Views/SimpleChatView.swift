import SwiftUI
import AppKit

// Pure AppKit chat window that WILL accept keyboard input
struct SimpleChatView: NSViewControllerRepresentable {
    typealias NSViewControllerType = SimpleChatViewController
    
    func makeNSViewController(context: Context) -> SimpleChatViewController {
        return SimpleChatViewController()
    }
    
    func updateNSViewController(_ nsViewController: SimpleChatViewController, context: Context) {
        // No updates needed
    }
}

class SimpleChatViewController: NSViewController, NSTextFieldDelegate {
    private var scrollView: NSScrollView!
    private var messagesStackView: NSStackView!
    private var inputField: NSTextField!
    private var sendButton: NSButton!
    private var chatViewModel = ChatViewModel()
    
    override func loadView() {
        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        self.view = containerView
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        // Force the input field to become first responder
        view.window?.makeFirstResponder(inputField)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    private func setupUI() {
        view.wantsLayer = true
        
        // Messages scroll view
        scrollView = NSScrollView(frame: .zero)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.backgroundColor = .clear
        
        messagesStackView = NSStackView()
        messagesStackView.orientation = .vertical
        messagesStackView.alignment = .leading
        messagesStackView.spacing = 12
        messagesStackView.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        
        scrollView.documentView = messagesStackView
        view.addSubview(scrollView)
        
        // Input container
        let inputContainer = NSView(frame: .zero)
        inputContainer.translatesAutoresizingMaskIntoConstraints = false
        inputContainer.wantsLayer = true
        inputContainer.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        view.addSubview(inputContainer)
        
        // Input field
        inputField = NSTextField(frame: .zero)
        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputField.placeholderString = "Type your question here..."
        inputField.font = .systemFont(ofSize: 14)
        inputField.focusRingType = .default
        inputField.delegate = self
        inputContainer.addSubview(inputField)
        
        // Send button
        sendButton = NSButton(title: "Send", target: self, action: #selector(sendMessage))
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.bezelStyle = .rounded
        sendButton.keyEquivalent = "\r"
        inputContainer.addSubview(sendButton)
        
        // Layout constraints
        NSLayoutConstraint.activate([
            // Scroll view
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: inputContainer.topAnchor),
            
            // Input container
            inputContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            inputContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            inputContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            inputContainer.heightAnchor.constraint(equalToConstant: 60),
            
            // Input field
            inputField.leadingAnchor.constraint(equalTo: inputContainer.leadingAnchor, constant: 16),
            inputField.centerYAnchor.constraint(equalTo: inputContainer.centerYAnchor),
            inputField.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -12),
            
            // Send button
            sendButton.trailingAnchor.constraint(equalTo: inputContainer.trailingAnchor, constant: -16),
            sendButton.centerYAnchor.constraint(equalTo: inputContainer.centerYAnchor),
            sendButton.widthAnchor.constraint(equalToConstant: 80)
        ])
        
        // Add welcome message
        addMessage("Welcome! Ask me anything about your conversations.", isUser: false)
    }
    
    @objc private func sendMessage() {
        let text = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        
        // Add user message
        addMessage(text, isUser: true)
        inputField.stringValue = ""
        
        // Send to chat service
        Task { @MainActor in
            await chatViewModel.sendMessage(text)
            
            // Get response
            if let lastMessage = chatViewModel.messages.last, !lastMessage.isUser {
                addMessage(lastMessage.content, isUser: false)
            }
        }
    }
    
    private func addMessage(_ text: String, isUser: Bool) {
        let messageView = NSView()
        messageView.wantsLayer = true
        
        let textField = NSTextField(wrappingLabelWithString: text)
        textField.font = .systemFont(ofSize: 14)
        textField.textColor = isUser ? .white : .labelColor
        textField.backgroundColor = .clear
        textField.isBordered = false
        textField.isEditable = false
        textField.isSelectable = true
        textField.maximumNumberOfLines = 0
        textField.lineBreakMode = .byWordWrapping
        textField.translatesAutoresizingMaskIntoConstraints = false
        
        let bubble = NSView()
        bubble.wantsLayer = true
        bubble.layer?.backgroundColor = (isUser ? NSColor.systemBlue : NSColor.systemGray.withAlphaComponent(0.2)).cgColor
        bubble.layer?.cornerRadius = 12
        bubble.translatesAutoresizingMaskIntoConstraints = false
        
        bubble.addSubview(textField)
        messageView.addSubview(bubble)
        
        NSLayoutConstraint.activate([
            textField.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 8),
            textField.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 12),
            textField.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -12),
            textField.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -8),
            
            bubble.topAnchor.constraint(equalTo: messageView.topAnchor),
            bubble.bottomAnchor.constraint(equalTo: messageView.bottomAnchor),
            bubble.widthAnchor.constraint(lessThanOrEqualToConstant: 500)
        ])
        
        if isUser {
            bubble.trailingAnchor.constraint(equalTo: messageView.trailingAnchor).isActive = true
        } else {
            bubble.leadingAnchor.constraint(equalTo: messageView.leadingAnchor).isActive = true
        }
        
        messagesStackView.addArrangedSubview(messageView)
        
        // Scroll to bottom
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.messagesStackView.superview?.scroll(NSPoint(x: 0, y: self.messagesStackView.frame.height))
        }
    }
    
    // NSTextFieldDelegate
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            sendMessage()
            return true
        }
        return false
    }
}
