import SwiftUI

struct WelcomeView: View {
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            
            // Minimal Logo
            Image(systemName: "sparkles") // Placeholder for a subtle logo
                .font(.system(size: 24))
                .foregroundStyle(
                    LinearGradient(
                        colors: [.moleculicBlue, .moleculicPurple],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .opacity(0.8)
            
            // Greeting
            Text("Afternoon, User") // We can make this dynamic later
                .font(.outfit(size: 32, weight: .light)) // Light weight for elegance
                .foregroundColor(Color(hex: "e2e2e2")) // Off-white
            
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.moleculicDarkBg)
    }
}
