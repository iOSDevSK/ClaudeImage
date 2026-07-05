import Cocoa
import ApplicationServices
import UniformTypeIdentifiers

// Marks synthetic Cmd+V events posted by this app so the event tap lets them through.
let kMagicUserData: Int64 = 0x434C4449 // "CLDI"

private func tapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
    let delegate = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
    return delegate.handle(type: type, event: event)
}

func dbg(_ message: String) {
    let line = "\(Date()) \(message)\n"
    let url = URL(fileURLWithPath: "/tmp/ClaudeImage.log")
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(line.data(using: .utf8)!)
        try? handle.close()
    } else {
        try? line.write(to: url, atomically: true, encoding: .utf8)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?
    private var enabled = true

    // Apps where Cmd+V with an image on the clipboard becomes a file-path paste.
    private let terminalBundleIDs: Set<String> = [
        "com.googlecode.iterm2",
        "com.apple.Terminal",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.github.wez.wezterm",
        "com.mitchellh.ghostty",
    ]

    private let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp",
    ]

    private let saveDir: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Pictures/ClaudeImage", isDirectory: true)

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        cleanupOldImages()
        setupStatusItem()
        startTapWhenTrusted()
    }

    // MARK: - Status bar

    private func setupStatusItem() {
        // macOS 26 multi-display bug: without a stored preferred position the
        // status item gets parked off-screen (x < 0). Seed a sane position.
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "NSStatusItem Preferred Position Item-0") == nil {
            defaults.set(200.0, forKey: "NSStatusItem Preferred Position Item-0")
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = true
        dbg("statusItem created, button=\(item.button != nil ? "yes" : "nil")")
        if let button = item.button {
            // Colored app icon so the item is easy to spot in the menu bar.
            let icon = NSApp.applicationIconImage.copy() as? NSImage
            icon?.size = NSSize(width: 18, height: 18)
            button.image = icon ?? NSImage(
                systemSymbolName: "photo.on.rectangle.angled",
                accessibilityDescription: "ClaudeImage"
            )
            button.toolTip = "ClaudeImage"
            dbg("button image=\(button.image.map { "\($0.size)" } ?? "nil") appIcon=\(NSApp.applicationIconImage.isValid)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let item = self?.statusItem else { dbg("statusItem deallocated!"); return }
            let frame = item.button?.window?.frame
            dbg("after 1.5s: isVisible=\(item.isVisible) windowFrame=\(frame.map { "\($0)" } ?? "nil")")
            for (i, screen) in NSScreen.screens.enumerated() {
                dbg("screen \(i): \(screen.frame) main=\(screen == NSScreen.main)")
            }
        }
        let menu = NSMenu()

        let toggle = NSMenuItem(title: "Zapnuté", action: #selector(toggleEnabled(_:)), keyEquivalent: "")
        toggle.target = self
        toggle.state = .on
        menu.addItem(toggle)

        let openFolder = NSMenuItem(
            title: "Otvoriť priečinok s obrázkami",
            action: #selector(openFolder(_:)),
            keyEquivalent: ""
        )
        openFolder.target = self
        menu.addItem(openFolder)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "Ukončiť ClaudeImage",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))

        item.menu = menu
        statusItem = item
    }

    @objc private func toggleEnabled(_ sender: NSMenuItem) {
        enabled.toggle()
        sender.state = enabled ? .on : .off
    }

    @objc private func openFolder(_ sender: NSMenuItem) {
        NSWorkspace.shared.open(saveDir)
    }

    // MARK: - Event tap

    private func startTapWhenTrusted() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(prompt) {
            createTap()
        } else {
            // Wait for the user to grant Accessibility, then attach without restart.
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
                guard AXIsProcessTrusted() else { return }
                timer.invalidate()
                self?.createTap()
            }
        }
    }

    private func createTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: tapCallback,
            userInfo: refcon
        ) else {
            NSLog("ClaudeImage: event tap creation failed (missing Accessibility permission?)")
            return
        }
        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        NSLog("ClaudeImage: event tap active")
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard enabled, type == .keyDown else { return Unmanaged.passUnretained(event) }

        // Let our own synthetic Cmd+V through.
        if event.getIntegerValueField(.eventSourceUserData) == kMagicUserData {
            return Unmanaged.passUnretained(event)
        }

        // Plain Cmd+V only (keycode 9 = V), no extra modifiers.
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        guard keyCode == 9,
              flags.contains(.maskCommand),
              !flags.contains(.maskShift),
              !flags.contains(.maskAlternate),
              !flags.contains(.maskControl)
        else { return Unmanaged.passUnretained(event) }

        guard let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              terminalBundleIDs.contains(bundleID)
        else { return Unmanaged.passUnretained(event) }

        guard let pastedText = imagePathsFromPasteboard() else {
            return Unmanaged.passUnretained(event)
        }

        DispatchQueue.main.async { [weak self] in
            self?.pasteAsText(pastedText)
        }
        return nil // swallow the original Cmd+V
    }

    // MARK: - Clipboard → file path

    /// Returns the text to paste (escaped image path(s)), or nil when the
    /// clipboard content should be pasted normally.
    private func imagePathsFromPasteboard() -> String? {
        let pb = NSPasteboard.general

        // Copied file(s): paste their paths directly, but only when ALL are images.
        if let urls = pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            let images = urls.filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            guard images.count == urls.count else { return nil }
            return images.map { shellEscape($0.path) }.joined(separator: " ") + " "
        }

        // Text on the clipboard means the user copied text — don't interfere.
        if pb.string(forType: .string) != nil { return nil }

        // Raw image data (screenshot Copy): save as PNG.
        let pngData: Data?
        if let png = pb.data(forType: .png) {
            pngData = png
        } else if let tiff = pb.data(forType: .tiff),
                  let rep = NSBitmapImageRep(data: tiff) {
            pngData = rep.representation(using: .png, properties: [:])
        } else {
            pngData = nil
        }
        guard let data = pngData else { return nil }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        var url = saveDir.appendingPathComponent("img-\(formatter.string(from: Date())).png")
        var counter = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = saveDir.appendingPathComponent("img-\(formatter.string(from: Date()))-\(counter).png")
            counter += 1
        }
        do {
            try data.write(to: url)
        } catch {
            NSLog("ClaudeImage: failed to save image: \(error)")
            return nil
        }
        return shellEscape(url.path) + " "
    }

    /// Backslash-escape the same characters a terminal drag & drop would.
    private func shellEscape(_ path: String) -> String {
        let specials: Set<Character> = [
            " ", "'", "\"", "(", ")", "&", ";", "|", "<", ">",
            "$", "`", "\\", "!", "*", "?", "[", "]", "{", "}", "#",
        ]
        var out = ""
        for ch in path {
            if specials.contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    // MARK: - Paste

    private func pasteAsText(_ text: String) {
        let pb = NSPasteboard.general

        // Snapshot current clipboard so it can be restored after the paste.
        let saved: [NSPasteboardItem] = (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }

        pb.clearContents()
        pb.setString(text, forType: .string)

        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        source.userData = kMagicUserData
        let vKey: CGKeyCode = 9
        if let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
           let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false) {
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }

        // Restore the original clipboard (the image) after the terminal has pasted.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            pb.clearContents()
            pb.writeObjects(saved)
        }
    }

    // MARK: - Housekeeping

    private func cleanupOldImages() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: saveDir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        for file in files where file.pathExtension.lowercased() == "png" {
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey])
            if let modified = values?.contentModificationDate, modified < cutoff {
                try? fm.removeItem(at: file)
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
