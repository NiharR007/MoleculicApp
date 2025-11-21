import SwiftUI
import SceneKit

struct Moleculic3DView: NSViewRepresentable {
    let animationStyle: AnimationStyle
    
    enum AnimationStyle: String, CaseIterable, Identifiable {
        case rotation = "Slow Rotation"
        case pulse = "Breathing Pulse"
        case wave = "Diagonal Wave"
        case float = "Floating Atoms"
        
        var id: String { self.rawValue }
    }
    
    func makeNSView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.scene = createScene()
        scnView.allowsCameraControl = true
        scnView.autoenablesDefaultLighting = true
        scnView.backgroundColor = .clear
        scnView.antialiasingMode = .multisampling4X
        return scnView
    }
    
    func updateNSView(_ scnView: SCNView, context: Context) {
        // Update animation based on style
        scnView.scene?.rootNode.removeAllActions()
        
        // Reset nodes to base state if needed (omitted for simplicity, assuming full rebuild or action override)
        // For a robust demo, we might want to clear and rebuild or just apply different actions.
        // Let's apply the action to the container node.
        
        guard let container = scnView.scene?.rootNode.childNode(withName: "container", recursively: false) else { return }
        container.removeAllActions()
        
        // Stop all individual node actions first
        container.enumerateChildNodes { node, _ in
            node.removeAllActions()
        }
        
        switch animationStyle {
        case .rotation:
            let rotate = SCNAction.repeatForever(SCNAction.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 20))
            container.runAction(rotate)
            
        case .pulse:
            // Pulse the scale of the whole container or individual atoms
            let scaleUp = SCNAction.scale(to: 1.1, duration: 2)
            let scaleDown = SCNAction.scale(to: 0.9, duration: 2)
            scaleUp.timingMode = .easeInEaseOut
            scaleDown.timingMode = .easeInEaseOut
            let sequence = SCNAction.sequence([scaleUp, scaleDown])
            container.runAction(SCNAction.repeatForever(sequence))
            
            // Also pulse individual atoms with offset
            container.enumerateChildNodes { node, _ in
                if node.geometry is SCNSphere {
                    let wait = SCNAction.wait(duration: Double.random(in: 0...1))
                    let pUp = SCNAction.scale(to: 1.2, duration: 1.5)
                    let pDown = SCNAction.scale(to: 1.0, duration: 1.5)
                    pUp.timingMode = .easeInEaseOut
                    pDown.timingMode = .easeInEaseOut
                    node.runAction(SCNAction.sequence([wait, SCNAction.repeatForever(SCNAction.sequence([pUp, pDown]))]))
                }
            }
            
        case .wave:
            // Diagonal wave effect on position or scale
            container.enumerateChildNodes { node, _ in
                guard node.geometry is SCNSphere else { return }
                let pos = node.position
                // Calculate diagonal projection
                let diagonalVal = pos.x + pos.y
                let delay = (diagonalVal + 5) * 0.2 // Normalize delay
                
                let moveUp = SCNAction.moveBy(x: 0, y: 0, z: 0.5, duration: 1)
                let moveDown = SCNAction.moveBy(x: 0, y: 0, z: -0.5, duration: 1)
                moveUp.timingMode = .easeInEaseOut
                moveDown.timingMode = .easeInEaseOut
                
                let seq = SCNAction.sequence([moveUp, moveDown])
                let forever = SCNAction.repeatForever(seq)
                let wait = SCNAction.wait(duration: TimeInterval(delay))
                
                node.runAction(SCNAction.sequence([wait, forever]))
            }
            
        case .float:
            // Random floating movement
            container.enumerateChildNodes { node, _ in
                guard node.geometry is SCNSphere else { return }
                let randomX = CGFloat.random(in: -0.2...0.2)
                let randomY = CGFloat.random(in: -0.2...0.2)
                let randomZ = CGFloat.random(in: -0.2...0.2)
                
                let move1 = SCNAction.moveBy(x: randomX, y: randomY, z: randomZ, duration: 3)
                let move2 = SCNAction.moveBy(x: -randomX, y: -randomY, z: -randomZ, duration: 3)
                move1.timingMode = .easeInEaseOut
                move2.timingMode = .easeInEaseOut
                
                let seq = SCNAction.sequence([move1, move2])
                node.runAction(SCNAction.repeatForever(seq))
            }
        }
    }
    
    func createScene() -> SCNScene {
        let scene = SCNScene()
        
        let container = SCNNode()
        container.name = "container"
        scene.rootNode.addChildNode(container)
        
        // Grid configuration
        let rows = 5
        let cols = 5
        let spacing: Float = 1.2
        
        // Colors based on the logo (Teal, Purple, Blue)
        let colors: [NSColor] = [
            NSColor(red: 0.2, green: 0.8, blue: 0.8, alpha: 1), // Teal
            NSColor(red: 0.6, green: 0.4, blue: 0.9, alpha: 1), // Purple
            NSColor(red: 0.3, green: 0.6, blue: 1.0, alpha: 1)  // Blue
        ]
        
        for row in 0..<rows {
            for col in 0..<cols {
                // Create Sphere (Atom)
                let sphere = SCNSphere(radius: 0.25)
                let node = SCNNode(geometry: sphere)
                
                // Center the grid
                let x = (Float(col) - Float(cols-1)/2) * spacing
                let y = (Float(row) - Float(rows-1)/2) * spacing
                node.position = SCNVector3(x, y, 0)
                
                // Color logic: Diagonal gradient pattern
                let colorIndex = (row + col) % colors.count
                sphere.firstMaterial?.diffuse.contents = colors[colorIndex]
                sphere.firstMaterial?.specular.contents = NSColor.white
                sphere.firstMaterial?.shininess = 50
                
                container.addChildNode(node)
                
                // Add connections (Cylinders)
                // Connect to right
                if col < cols - 1 {
                    createConnection(from: SCNVector3(x, y, 0), to: SCNVector3(x + spacing, y, 0), color: colors[colorIndex], parent: container)
                }
                // Connect to top
                if row < rows - 1 {
                    createConnection(from: SCNVector3(x, y, 0), to: SCNVector3(x, y + spacing, 0), color: colors[colorIndex], parent: container)
                }
                // Connect diagonal (optional, based on logo style)
                // The logo has diagonal connections. Let's add them.
                if col < cols - 1 && row < rows - 1 {
                     createConnection(from: SCNVector3(x, y, 0), to: SCNVector3(x + spacing, y + spacing, 0), color: colors[colorIndex].withAlphaComponent(0.5), parent: container)
                }
            }
        }
        
        // Add Camera
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.position = SCNVector3(0, 0, 12)
        scene.rootNode.addChildNode(cameraNode)
        
        // Add Lights
        let omniLight = SCNNode()
        omniLight.light = SCNLight()
        omniLight.light?.type = .omni
        omniLight.position = SCNVector3(0, 10, 10)
        scene.rootNode.addChildNode(omniLight)
        
        let ambientLight = SCNNode()
        ambientLight.light = SCNLight()
        ambientLight.light?.type = .ambient
        ambientLight.light?.color = NSColor(white: 0.3, alpha: 1)
        scene.rootNode.addChildNode(ambientLight)
        
        return scene
    }
    
    func createConnection(from start: SCNVector3, to end: SCNVector3, color: NSColor, parent: SCNNode) {
        let vector = SCNVector3(end.x - start.x, end.y - start.y, end.z - start.z)
        let distance = sqrt(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)
        let mid = SCNVector3((start.x + end.x) / 2, (start.y + end.y) / 2, (start.z + end.z) / 2)
        
        let cylinder = SCNCylinder(radius: 0.05, height: CGFloat(distance))
        cylinder.firstMaterial?.diffuse.contents = color.withAlphaComponent(0.6)
        
        let node = SCNNode(geometry: cylinder)
        node.position = mid
        
        // Correct approach for Cylinder alignment:
        // 1. Place at midpoint.
        // 2. Look at end point.
        // 3. Rotate 90 degrees on X axis because Cylinder is vertical (Y) but LookAt aligns Z.
        
        node.look(at: end)
        node.eulerAngles.x -= CGFloat(Float.pi / 2)
        
        parent.addChildNode(node)
    }
}

// Helper for look at
extension SCNNode {
    // SCNNode has look(at:) built-in
}
