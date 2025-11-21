import SwiftUI

struct FigmaLogoView: View {
    // Node definition matching the React code
    struct Node: Identifiable {
        let id = UUID()
        let x: CGFloat
        let y: CGFloat
        let size: CGFloat
        let color: Color
        let delay: Double
    }
    
    struct Connection: Identifiable {
        let id = UUID()
        let from: Node
        let to: Node
        let delay: Double
    }
    
    // Data from AnimatedLogo.tsx - Updated with DesignSystem colors
    let nodes: [Node] = [
        // Row 1
        Node(x: 60, y: 60, size: 24, color: .moleculicBlueLight, delay: 0),
        Node(x: 180, y: 60, size: 24, color: .moleculicPurple, delay: 0.1),
        Node(x: 300, y: 60, size: 24, color: .moleculicTeal, delay: 0.2),
        Node(x: 420, y: 60, size: 24, color: .moleculicPurple, delay: 0.3),
        Node(x: 540, y: 60, size: 24, color: .moleculicTealLight, delay: 0.4),
        
        // Row 2
        Node(x: 60, y: 180, size: 24, color: .moleculicBlueLight, delay: 0.5),
        Node(x: 180, y: 180, size: 48, color: .moleculicBlue, delay: 0.6),
        Node(x: 300, y: 180, size: 48, color: .moleculicPurple, delay: 0.7),
        Node(x: 420, y: 180, size: 48, color: .moleculicTeal, delay: 0.8),
        Node(x: 540, y: 180, size: 24, color: .moleculicPurpleLight, delay: 0.9),
        
        // Row 3
        Node(x: 60, y: 300, size: 24, color: .moleculicTeal, delay: 1.0),
        Node(x: 180, y: 300, size: 48, color: .moleculicPurple, delay: 1.1),
        Node(x: 300, y: 300, size: 56, color: .moleculicBlue, delay: 1.2),
        Node(x: 420, y: 300, size: 48, color: .moleculicPurple, delay: 1.3),
        Node(x: 540, y: 300, size: 24, color: .moleculicTeal, delay: 1.4),
        
        // Row 4
        Node(x: 60, y: 420, size: 24, color: .moleculicTeal, delay: 1.5),
        Node(x: 180, y: 420, size: 48, color: .moleculicBlue, delay: 1.6),
        Node(x: 300, y: 420, size: 48, color: .moleculicPurple, delay: 1.7),
        Node(x: 420, y: 420, size: 48, color: .moleculicTeal, delay: 1.8),
        Node(x: 540, y: 420, size: 24, color: .moleculicBlueLight, delay: 1.9),
        
        // Row 5
        Node(x: 60, y: 540, size: 24, color: .moleculicTealLight, delay: 2.0),
        Node(x: 180, y: 540, size: 24, color: .moleculicBlueLight, delay: 2.1),
        Node(x: 300, y: 540, size: 24, color: .moleculicPurple, delay: 2.2),
        Node(x: 420, y: 540, size: 24, color: .moleculicTeal, delay: 2.3),
        Node(x: 540, y: 540, size: 24, color: .moleculicBlueLight, delay: 2.4),
    ]
    
    var connections: [Connection] {
        var conns: [Connection] = []
        for i in 0..<nodes.count {
            for j in (i+1)..<nodes.count {
                let node1 = nodes[i]
                let node2 = nodes[j]
                let distance = sqrt(pow(node2.x - node1.x, 2) + pow(node2.y - node1.y, 2))
                
                // Connect nodes that are approximately 120 units apart (diagonal neighbors)
                if distance > 115 && distance < 135 {
                    conns.append(Connection(from: node1, to: node2, delay: min(node1.delay, node2.delay)))
                }
            }
        }
        return conns
    }
    
    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width, geometry.size.height) / 600.0
            let offsetX = (geometry.size.width - 600 * scale) / 2
            let offsetY = (geometry.size.height - 600 * scale) / 2
            
            ZStack {
                // Background
                Color.black.opacity(0.9).edgesIgnoringSafeArea(.all)
                
                ZStack {
                    // Connections
                    ForEach(connections) { conn in
                        AnimatedLine(from: CGPoint(x: conn.from.x, y: conn.from.y),
                                     to: CGPoint(x: conn.to.x, y: conn.to.y),
                                     color: conn.from.color,
                                     delay: conn.delay)
                    }
                    
                    // Nodes
                    ForEach(nodes) { node in
                        AnimatedNode(node: node)
                    }
                }
                .scaleEffect(scale)
                .offset(x: offsetX, y: offsetY)
            }
        }
    }
}

struct AnimatedLine: View {
    let from: CGPoint
    let to: CGPoint
    let color: Color
    let delay: Double
    
    @State private var progress: CGFloat = 0
    @State private var opacity: Double = 0
    
    var body: some View {
        Path { path in
            path.move(to: from)
            path.addLine(to: to)
        }
        .trim(from: 0, to: progress)
        .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
        .opacity(opacity)
        .onAppear {
            withAnimation(Animation.easeInOut(duration: 0.8).repeatForever(autoreverses: true).delay(delay * 0.1)) {
                progress = 1.0
                opacity = 0.3
            }
        }
    }
}

struct AnimatedNode: View {
    let node: FigmaLogoView.Node
    
    @State private var scale: CGFloat = 0
    @State private var opacity: Double = 0
    
    var body: some View {
        ZStack {
            // Main Circle
            Circle()
                .fill(node.color)
                .frame(width: node.size, height: node.size)
                .position(x: node.x, y: node.y)
                .scaleEffect(scale)
                .opacity(opacity)
                .onAppear {
                    withAnimation(Animation.easeOut(duration: 0.6).repeatForever(autoreverses: true).delay(node.delay * 0.1)) {
                        scale = 1.0
                        opacity = 1.0
                    }
                }
            
            // Pulsing effect for larger nodes
            if node.size >= 48 {
                PulsingCircle(node: node)
            }
        }
    }
}

struct PulsingCircle: View {
    let node: FigmaLogoView.Node
    @State private var scale: CGFloat = 1.0
    @State private var opacity: Double = 0.8
    
    var body: some View {
        Circle()
            .stroke(node.color, lineWidth: 2)
            .frame(width: node.size, height: node.size)
            .position(x: node.x, y: node.y)
            .scaleEffect(scale)
            .opacity(opacity)
            .onAppear {
                withAnimation(Animation.easeInOut(duration: 2.0).repeatForever(autoreverses: false).delay(node.delay * 0.1)) {
                    scale = 1.5
                    opacity = 0.0
                }
            }
    }
}

// Helper for Hex Colors
extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (1, 1, 1, 0)
        }

        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue:  Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}
