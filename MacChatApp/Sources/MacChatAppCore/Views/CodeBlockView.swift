import SwiftUI
import MarkdownUI

struct CodeBlockView: View {
    let configuration: CodeBlockConfiguration
    @State private var isHovering = false
    @State private var isCopied = false
    
    var body: some View {
        VStack(spacing: 0) {
            // Header with Language and Copy Button
            HStack {
                Text(configuration.language ?? "text")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundColor(.gray)
                    .textCase(.uppercase)
                
                Spacer()
                
                Button(action: copyToClipboard) {
                    HStack(spacing: 4) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 12))
                        Text(isCopied ? "Copied!" : "Copy")
                            .font(.system(size: 12))
                    }
                    .foregroundColor(isCopied ? .green : .gray)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(4)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.3))
            
            // Code Content
            ScrollView(.horizontal, showsIndicators: true) {
                Text(configuration.content)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(Color(hex: "e2e2e2")) // Off-white for code
                    .padding(12)
                    .frame(minWidth: 100, alignment: .leading)
            }
        }
        .background(Color.moleculicPanelBg)
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        )
        .padding(.vertical, 8)
        .onHover { hovering in
            isHovering = hovering
        }
    }
    
    private func copyToClipboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(configuration.content, forType: .string)
        
        withAnimation {
            isCopied = true
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation {
                isCopied = false
            }
        }
    }
}
