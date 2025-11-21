import SwiftUI
import AppKit
import MacChatAppCore

@main
struct MacChatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 800, minHeight: 600)
                .onAppear {
                    // Ensure window activation
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        NSApp.activate(ignoringOtherApps: true)
                        if let window = NSApp.windows.first {
                            window.makeKeyAndOrderFront(nil)
                        }
                    }
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Register custom fonts
        DesignSystem.registerFonts()
        
        // Debug: Print available fonts
        for family in NSFontManager.shared.availableFontFamilies {
            if family.contains("Outfit") {
                print("Found font family: \(family)")
                if let fonts = NSFontManager.shared.availableMembers(ofFontFamily: family) {
                    for font in fonts {
                        print("  - \(font)")
                    }
                }
            }
        }
        
        // Activate the app and make windows key
        NSApp.activate(ignoringOtherApps: true)
        
        // Ensure all windows are key
        for window in NSApp.windows {
            window.makeKeyAndOrderFront(nil)
        }
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}
