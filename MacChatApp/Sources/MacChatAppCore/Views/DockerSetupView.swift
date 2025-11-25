import SwiftUI

struct DockerSetupView: View {
    let isMissing: Bool
    
    var body: some View {
        VStack(spacing: 30) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 60))
                .foregroundColor(.yellow)
            
            Text(isMissing ? "Docker Not Found" : "Docker Not Running")
                .font(.moleculicDisplay)
                .fontWeight(.bold)
            
            Text(isMissing 
                 ? "Moleculic requires Docker Desktop to run. Please install it to continue."
                 : "Moleculic requires Docker Desktop to be running. We tried to start it but timed out."
            )
            .font(.moleculicBody)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
            .foregroundColor(.white.opacity(0.8))
            
            if isMissing {
                Link(destination: URL(string: "https://www.docker.com/products/docker-desktop/")!) {
                    HStack {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Download Docker Desktop")
                    }
                    .padding()
                    .background(Color.moleculicBlue)
                    .foregroundColor(.white)
                    .cornerRadius(10)
                }
            }
            
            Button(action: {
                NSApplication.shared.terminate(nil)
            }) {
                Text("Quit and Restart App")
                    .padding()
                    .background(Color.white.opacity(0.1))
                    .foregroundColor(.white)
                    .cornerRadius(10)
            }
        }
        .padding(50)
        .frame(maxWidth: 500)
        .background(Color.moleculicPanelBg)
        .cornerRadius(20)
        .shadow(radius: 20)
    }
}
