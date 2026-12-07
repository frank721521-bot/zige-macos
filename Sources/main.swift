import AppKit
import Carbon.HIToolbox
import Foundation
import ServiceManagement
import WebKit

// MARK: - Constants

private enum AppConfig {
    static let bundleId = "com.zige.menubar"
    static let appName = "字格"
    static let defaultWidth: CGFloat = 1120
    static let defaultHeight: CGFloat = 700
    static let minWidth: CGFloat = 760
    static let minHeight: CGFloat = 520
    static let schemeName = "zige"
    static let entryURLString = "zige://app/index.html"
    static let reopenNotification = Notification.Name("com.zige.menubar.reopen")
    static let frameWidthKey = "ZigePanelWidth"
    static let frameHeightKey = "ZigePanelHeight"
}

// MARK: - Custom URL Scheme Handler (Reliable Offline Origin + Persistent localStorage)

final class LocalHTMLSchemeHandler: NSObject, WKURLSchemeHandler {
    private let htmlData: Data

    init(htmlURL: URL) {
        self.htmlData = (try? Data(contentsOf: htmlURL)) ?? Data("<h1>未能加载 字格-X排版台.html</h1>".utf8)
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let url = urlSchemeTask.request.url ?? URL(string: AppConfig.entryURLString)!
        let headers: [String: String] = [
            "Content-Type": "text/html; charset=utf-8",
            "Content-Length": "\(htmlData.count)",
            "Cache-Control": "no-cache"
        ]
        if let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) {
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(htmlData)
            urlSchemeTask.didFinish()
        } else {
            let response = URLResponse(
                url: url,
                mimeType: "text/html",
                expectedContentLength: htmlData.count,
                textEncodingName: "utf-8"
            )
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(htmlData)
            urlSchemeTask.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

// MARK: - Persistent Native Storage (Guarantees localStorage Survival Across Restarts)

final class PersistentStorageStore {
    private let fileURL: URL
    private var data: [String: String] = [:]

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent(AppConfig.appName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("localStorage.json")
        if let raw = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: raw) {
            self.data = decoded
        }
    }

    func initialJSONLiteral() -> String {
        guard let encoded = try? JSONEncoder().encode(data),
              let str = String(data: encoded, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    func set(key: String, value: String) {
        data[key] = value
        persist()
    }

    func remove(key: String) {
        data.removeValue(forKey: key)
        persist()
    }

    func clear() {
        data.removeAll()
        persist()
    }

    private func persist() {
        if let encoded = try? JSONEncoder().encode(data) {
            try? encoded.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - Native JS Bridge (Clipboard + Persistent Storage + Window Drag)

final class NativeBridge: NSObject, WKScriptMessageHandler {
    let storage = PersistentStorageStore()
    weak var panel: NSPanel?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "nativeCopy":
            if let text = message.body as? String {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
            }
        case "nativeStorage":
            guard let dict = message.body as? [String: Any],
                  let op = dict["op"] as? String else { return }
            switch op {
            case "set":
                if let k = dict["key"] as? String, let v = dict["value"] as? String {
                    storage.set(key: k, value: v)
                }
            case "remove":
                if let k = dict["key"] as? String {
                    storage.remove(key: k)
                }
            case "clear":
                storage.clear()
            default:
                break
            }
        case "nativeWindowDrag":
            if let panel, let event = NSApp.currentEvent {
                panel.performDrag(with: event)
            }
        default:
            break
        }
    }
}

// MARK: - Floating Resizable Panel

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Ensure standard Edit shortcuts (Cmd+C/V/X/A/Z/Shift+Z) always route cleanly
        // even in LSUIElement menu bar apps, while letting Cmd+Shift+C pass through to WKWebView.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "c":
                if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) { return true }
            case "v":
                if NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self) { return true }
            case "x":
                if NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self) { return true }
            case "a":
                if NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self) { return true }
            case "z":
                if NSApp.sendAction(Selector(("undo:")), to: nil, from: self) { return true }
            case "w":
                orderOut(nil)
                return true
            default:
                break
            }
        } else if flags == [.command, .shift], let key = event.charactersIgnoringModifiers?.lowercased() {
            if key == "z" {
                if NSApp.sendAction(Selector(("redo:")), to: nil, from: self) { return true }
            }
            // Note: Cmd+Shift+C is intentionally NOT intercepted here so the HTML app's
            // keydown listener triggers copyPrimary() ("一键复制 X 安全格式").
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - Global Hotkey Manager (Option + Shift + X via Carbon RegisterEventHotKey)

final class GlobalHotKeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let callback: () -> Void

    init(keyCode: UInt32, modifiers: UInt32, callback: @escaping () -> Void) {
        self.callback = callback
        register(keyCode: keyCode, modifiers: modifiers)
    }

    private func register(keyCode: UInt32, modifiers: UInt32) {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let handler: EventHandlerUPP = { _, _, userData in
            guard let userData else { return noErr }
            let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async {
                manager.callback()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x5A494745), id: 1) // 'ZIGE'
        RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }
}

// MARK: - Launch at Login Manager (SMAppService with LaunchAgent Fallback)

enum LaunchAtLoginManager {
    private static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(AppConfig.bundleId).plist")
    }

    static var isEnabled: Bool {
        if #available(macOS 13.0, *) {
            if SMAppService.mainApp.status == .enabled {
                return true
            }
        }
        return FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    static func setEnabled(_ enabled: Bool) {
        if enabled {
            if #available(macOS 13.0, *) {
                do {
                    try SMAppService.mainApp.register()
                    // Remove legacy LaunchAgent if SMAppService succeeded
                    try? FileManager.default.removeItem(at: launchAgentURL)
                    return
                } catch {
                    // Fallback to LaunchAgent plist below
                }
            }
            installLaunchAgent()
        } else {
            if #available(macOS 13.0, *) {
                try? SMAppService.mainApp.unregister()
            }
            try? FileManager.default.removeItem(at: launchAgentURL)
        }
    }

    private static func installLaunchAgent() {
        let dir = launchAgentURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let appBundlePath = Bundle.main.bundlePath
        let plist: [String: Any] = [
            "Label": AppConfig.bundleId,
            "ProgramArguments": ["/usr/bin/open", "-a", appBundlePath],
            "RunAtLoad": true
        ]
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: launchAgentURL, options: .atomic)
        }
    }
}

// MARK: - Minimalist Template Grid Icon

private func makeMenuBarGridIcon() -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let image = NSImage(size: size, flipped: false) { _ in
        NSColor.black.setStroke()
        NSColor.black.setFill()

        // Outer editorial frame (crisp 14x14 centered inside 18x18)
        let frameRect = NSRect(x: 2.0, y: 2.0, width: 14.0, height: 14.0)
        let outerPath = NSBezierPath(roundedRect: frameRect, xRadius: 2.5, yRadius: 2.5)
        outerPath.lineWidth = 1.4
        outerPath.stroke()

        // Minimalist internal 2x2 grid cross (字格 character grid)
        let gridPath = NSBezierPath()
        gridPath.lineWidth = 1.15
        // Vertical center divider
        gridPath.move(to: NSPoint(x: 9.0, y: 2.4))
        gridPath.line(to: NSPoint(x: 9.0, y: 15.6))
        // Horizontal center divider
        gridPath.move(to: NSPoint(x: 2.4, y: 9.0))
        gridPath.line(to: NSPoint(x: 15.6, y: 9.0))
        gridPath.stroke()

        // Subtle solid accent square in top-left cell to make the icon unmistakable at a glance
        let dotRect = NSRect(x: 4.3, y: 10.7, width: 3.0, height: 3.0)
        let dotPath = NSBezierPath(roundedRect: dotRect, xRadius: 0.6, yRadius: 0.6)
        dotPath.fill()

        return true
    }
    image.isTemplate = true
    return image
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKUIDelegate {
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private var webView: WKWebView!
    private var schemeHandler: LocalHTMLSchemeHandler!
    private var nativeBridge = NativeBridge()
    private var hotKeyManager: GlobalHotKeyManager?
    private var globalMouseMonitor: Any?
    private var lastToggleTimestamp: TimeInterval = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure single instance: if already running, notify existing instance to show its panel and exit
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: AppConfig.bundleId)
        if running.count > 1 {
            DistributedNotificationCenter.default().post(name: AppConfig.reopenNotification, object: nil)
            NSApp.terminate(nil)
            return
        }

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleReopenNotification),
            name: AppConfig.reopenNotification,
            object: nil
        )

        setupMainMenu()
        setupStatusItem()
        setupFloatingPanel()
        setupGlobalHotKey()
        setupAutoDismissMonitors()

        // Open the floating window immediately on first launch so the user sees it right away
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.showPanel()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
        }
        savePanelSize()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    @objc private func handleReopenNotification() {
        DispatchQueue.main.async { [weak self] in
            self?.showPanel()
        }
    }

    // MARK: - Main Menu (Required for Native Cmd+C/V/X/A/Z in WKWebView)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: AppConfig.appName)
        appMenu.addItem(withTitle: "退出\(AppConfig.appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Status Bar Item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.image = makeMenuBarGridIcon()
        button.imagePosition = .imageOnly
        button.toolTip = "字格 — X 排版台 (⌥⇧X)"
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePanel()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePanel()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()

        let openTitle = panel.isVisible ? "隐藏排版窗" : "打开排版窗"
        let openItem = NSMenuItem(title: openTitle, action: #selector(togglePanelFromMenu), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let shortcutHint = NSMenuItem(title: "全局快捷键：⌥ ⇧ X", action: nil, keyEquivalent: "")
        shortcutHint.isEnabled = false
        menu.addItem(shortcutHint)

        menu.addItem(.separator())

        let launchItem = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        launchItem.target = self
        launchItem.state = LaunchAtLoginManager.isEnabled ? .on : .off
        menu.addItem(launchItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出字格", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func togglePanelFromMenu() {
        togglePanel()
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        let nextState = !LaunchAtLoginManager.isEnabled
        LaunchAtLoginManager.setEnabled(nextState)
        sender.state = LaunchAtLoginManager.isEnabled ? .on : .off
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Floating Panel & WKWebView

    private func setupFloatingPanel() {
        let savedWidth = UserDefaults.standard.double(forKey: AppConfig.frameWidthKey)
        let savedHeight = UserDefaults.standard.double(forKey: AppConfig.frameHeightKey)
        let width = savedWidth >= Double(AppConfig.minWidth) ? CGFloat(savedWidth) : AppConfig.defaultWidth
        let height = savedHeight >= Double(AppConfig.minHeight) ? CGFloat(savedHeight) : AppConfig.defaultHeight

        let initialRect = NSRect(x: 0, y: 0, width: width, height: height)
        panel = FloatingPanel(
            contentRect: initialRect,
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = AppConfig.appName
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.minSize = NSSize(width: AppConfig.minWidth, height: AppConfig.minHeight)
        panel.backgroundColor = NSColor(calibratedRed: 0.969, green: 0.969, blue: 0.961, alpha: 1.0)
        panel.hasShadow = true
        panel.delegate = self

        // Hide standard traffic lights so the web app's clean topbar aligns flush with the top-left
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        // Configure WKWebView with persistent WebsiteDataStore + custom scheme + native bridges
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")

        nativeBridge.panel = panel
        let contentController = WKUserContentController()
        contentController.add(nativeBridge, name: "nativeCopy")
        contentController.add(nativeBridge, name: "nativeStorage")
        contentController.add(nativeBridge, name: "nativeWindowDrag")

        let initialStorageJSON = nativeBridge.storage.initialJSONLiteral()

        // Bridge navigator.clipboard.writeText to native NSPasteboard, provide synchronous disk-backed
        // localStorage persistence, and allow dragging the floating panel from the empty topbar area.
        let bridgeJS = """
        (function() {
          try {
            const initialData = \(initialStorageJSON);
            const store = Object.assign(Object.create(null), initialData);
            const persistentStorage = {
              getItem: function(k) {
                const key = String(k);
                return Object.prototype.hasOwnProperty.call(store, key) ? store[key] : null;
              },
              setItem: function(k, v) {
                const key = String(k);
                const val = String(v);
                store[key] = val;
                try { window.webkit.messageHandlers.nativeStorage.postMessage({ op: 'set', key: key, value: val }); } catch (_) {}
              },
              removeItem: function(k) {
                const key = String(k);
                delete store[key];
                try { window.webkit.messageHandlers.nativeStorage.postMessage({ op: 'remove', key: key }); } catch (_) {}
              },
              clear: function() {
                for (const key of Object.keys(store)) delete store[key];
                try { window.webkit.messageHandlers.nativeStorage.postMessage({ op: 'clear' }); } catch (_) {}
              },
              key: function(index) {
                const keys = Object.keys(store);
                return index >= 0 && index < keys.length ? keys[index] : null;
              },
              get length() {
                return Object.keys(store).length;
              }
            };
            Object.defineProperty(window, 'localStorage', {
              value: persistentStorage,
              configurable: true
            });
          } catch (_) {}

          try {
            const nativeClipboard = {
              writeText: function(text) {
                return new Promise(function(resolve, reject) {
                  try {
                    window.webkit.messageHandlers.nativeCopy.postMessage(String(text));
                    resolve();
                  } catch (err) {
                    reject(err);
                  }
                });
              }
            };
            Object.defineProperty(navigator, 'clipboard', {
              value: nativeClipboard,
              configurable: true
            });
            try {
              Object.defineProperty(window, 'isSecureContext', {
                value: true,
                configurable: true
              });
            } catch (_) {}
          } catch (_) {}

          window.addEventListener('DOMContentLoaded', function() {
            const topbar = document.querySelector('.topbar');
            if (topbar) {
              topbar.style.webkitUserSelect = 'none';
              topbar.addEventListener('mousedown', function(e) {
                if (e.button !== 0) return;
                if (e.target && e.target.closest('button, input, textarea, select, a, label')) return;
                try { window.webkit.messageHandlers.nativeWindowDrag.postMessage(true); } catch (_) {}
              });
            }
          });
        })();
        """
        let bridgeScript = WKUserScript(
            source: bridgeJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        contentController.addUserScript(bridgeScript)
        config.userContentController = contentController

        guard let htmlURL = Bundle.main.url(forResource: "index", withExtension: "html") else {
            fatalError("Missing bundled Resources/index.html")
        }
        schemeHandler = LocalHTMLSchemeHandler(htmlURL: htmlURL)
        config.setURLSchemeHandler(schemeHandler, forURLScheme: AppConfig.schemeName)

        webView = WKWebView(frame: initialRect, configuration: config)
        webView.uiDelegate = self
        webView.autoresizingMask = [.width, .height]
        webView.setValue(false, forKey: "drawsBackground")

        panel.contentView = webView
        if let entryURL = URL(string: AppConfig.entryURLString) {
            webView.load(URLRequest(url: entryURL))
        }
    }

    // MARK: - Positioning & Visibility

    private func togglePanel() {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastToggleTimestamp < 0.15 { return }
        lastToggleTimestamp = now

        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        positionPanelUnderStatusItem()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(webView)
    }

    private func hidePanel() {
        savePanelSize()
        panel.orderOut(nil)
    }

    private func positionPanelUnderStatusItem() {
        let panelSize = panel.frame.size
        let screen = statusItem.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }

        var originX = visibleFrame.maxX - panelSize.width - 12
        var originY = visibleFrame.maxY - panelSize.height - 8

        if let buttonWindow = statusItem.button?.window {
            let buttonRect = buttonWindow.frame
            // Align panel right-ish under the menu bar icon, clamped to screen bounds
            let preferredX = buttonRect.midX - panelSize.width / 2.0
            let minX = visibleFrame.minX + 12
            let maxX = visibleFrame.maxX - panelSize.width - 12
            originX = min(max(preferredX, minX), maxX)
            originY = min(buttonRect.minY - panelSize.height - 6, visibleFrame.maxY - panelSize.height - 6)
        }

        originY = max(originY, visibleFrame.minY + 12)
        let clampedWidth = min(panelSize.width, visibleFrame.width - 24)
        let clampedHeight = min(panelSize.height, visibleFrame.height - 24)
        panel.setFrame(NSRect(x: originX, y: originY, width: clampedWidth, height: clampedHeight), display: true)
    }

    private func savePanelSize() {
        guard panel != nil else { return }
        let size = panel.frame.size
        if size.width >= AppConfig.minWidth && size.height >= AppConfig.minHeight {
            UserDefaults.standard.set(Double(size.width), forKey: AppConfig.frameWidthKey)
            UserDefaults.standard.set(Double(size.height), forKey: AppConfig.frameHeightKey)
        }
    }

    func windowDidResize(_ notification: Notification) {
        savePanelSize()
    }

    // MARK: - Global Hotkey & Click-Outside Auto-Hide

    private func setupGlobalHotKey() {
        // Option + Shift + X (kVK_ANSI_X = 0x07)
        hotKeyManager = GlobalHotKeyManager(
            keyCode: UInt32(kVK_ANSI_X),
            modifiers: UInt32(optionKey | shiftKey)
        ) { [weak self] in
            self?.togglePanel()
        }
    }

    private func setupAutoDismissMonitors() {
        // Automatically hide when user clicks into another application
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidResignActive),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )

        // Also dismiss when clicking on desktop / outside the floating panel
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            let mouseLoc = NSEvent.mouseLocation
            if self.panel.frame.contains(mouseLoc) { return }
            if let btnFrame = self.statusItem.button?.window?.frame, btnFrame.contains(mouseLoc) {
                return
            }
            self.hidePanel()
        }
    }

    @objc private func handleAppDidResignActive() {
        if panel.isVisible {
            hidePanel()
        }
    }

    // MARK: - WKUIDelegate (Support JS alert/confirm if ever invoked)

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = AppConfig.appName
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
        completionHandler()
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = AppConfig.appName
        alert.informativeText = message
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        let response = alert.runModal()
        completionHandler(response == .alertFirstButtonReturn)
    }
}

// MARK: - Entry Point

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
