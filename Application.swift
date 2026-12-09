import AppKit
import UniformTypeIdentifiers

@main
@MainActor
final class BlueprintApplication: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var request: Task<Void, Never>?
    private var viewer: BlueprintViewController?

    static func main() {
        let app = NSApplication.shared
        let delegate = BlueprintApplication()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Blueprint Look", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let file = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        let fileMenu = NSMenu(title: file.title)
        let open = fileMenu.addItem(withTitle: "Open Blueprint…", action: #selector(chooseFile), keyEquivalent: "o")
        open.target = self
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.submenu = fileMenu
        menu.addItem(file)
        NSApp.mainMenu = menu
        if window == nil { showWelcome() }
    }

    private func present(_ content: NSViewController, title: String, size: NSSize) {
        if window == nil {
            window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
            window?.isReleasedWhenClosed = false
            window?.center()
        }
        window?.contentViewController = content
        window?.setContentSize(size)
        window?.contentMinSize = .init(width: 365, height: 165)
        window?.title = title
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showWelcome() {
        let size = NSSize(width: 480, height: 190)
        let content = NSViewController()
        content.view = NSView(frame: NSRect(origin: .zero, size: size))
        let hint = NSTextField(wrappingLabelWithString:
            "Select a .litematic, .bp, .schem, or .schematic file in Finder and press Space to preview it."
        )
        hint.alignment = .center
        hint.font = .systemFont(ofSize: 15)
        let open = NSButton(title: "Open Blueprint…", target: self, action: #selector(chooseFile))
        open.bezelStyle = .rounded
        let stack = NSStackView(views: [hint, open])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.view.centerYAnchor),
            hint.widthAnchor.constraint(equalTo: content.view.widthAnchor, multiplier: 0.85)
        ])
        present(content, title: "Blueprint Look", size: size)
    }

    @objc private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [
            UTType(importedAs: "fi.dy.masa.litematic"), UTType(importedAs: "com.moulberry.axiom.blueprint"),
            UTType(importedAs: "org.spongepowered.schematic"), UTType(importedAs: "org.mcedit.schematic")
        ]
        panel.begin { [weak self] result in
            if result == .OK, let url = panel.url { self?.display(url) }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { display(url) }
    }

    private func display(_ url: URL) {
        request?.cancel()
        let viewController = viewer ?? BlueprintViewController()
        viewer = viewController
        viewController.showStatus("Reading blueprint…")
        present(viewController, title: url.lastPathComponent, size: NSSize(width: 760, height: 520))
        window?.representedURL = url
        request = Task {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let blueprint = try await Task.detached(priority: .userInitiated) { try Blueprint.open(url) }.value
                if !Task.isCancelled { viewController.show(blueprint) }
            } catch {
                if !Task.isCancelled { viewController.showStatus(error.localizedDescription) }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
