import SwiftUI
import AppKit

/// Native macOS 14+ Menu Bar app (`LSUIElement` / accessory activation policy).
@main
public struct AkibaruHostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller: HostController

    public init() {
        let hostController = HostController()
        _controller = StateObject(wrappedValue: hostController)
        hostController.startServices()
    }

    public var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(controller: controller)
        } label: {
            Label("AkibaruHost", systemImage: controller.isServerRunning ? "terminal.fill" : "terminal")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(controller: controller)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide Dock icon so AkibaruHost behaves as a pure menu bar utility (LSUIElement).
        NSApp.setActivationPolicy(.accessory)
    }
}
