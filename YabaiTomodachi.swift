#!/usr/bin/env swift

import Cocoa

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    var menu: NSMenu!
    
    // Cached State (Updated via background timer)
    var yabaiIsWorking: Bool = false
    var yabaiIsRunning: Bool = false
    var currentLayout: String = "unknown"
    var yabaiPath: String = ""
    
    var memoryManager: MemoryManager!
    
    // Timers
    var statusTimer: Timer?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Initialize status item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        
        if let button = statusItem.button {
            // Try multiple icon locations
            let iconPaths = [
                Bundle.main.path(forResource: "YabaiTomodachi", ofType: "icns"),
                Bundle.main.bundlePath + "/Contents/Resources/YabaiTomodachi.icns",
                FileManager.default.currentDirectoryPath + "/icons/YabaiTomodachi.icns"
            ]
            
            var iconLoaded = false
            for path in iconPaths.compactMap({ $0 }) {
                if let customIcon = NSImage(contentsOfFile: path) {
                    customIcon.size = NSSize(width: 18, height: 18)
                    button.image = customIcon
                    iconLoaded = true
                    break
                }
            }
            
            if !iconLoaded {
                button.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "yabai-tomodachi")
            }
        }
        
        menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        
        // Find binary first
        findYabaiBinary()
        
        memoryManager = MemoryManager(yabaiPath: yabaiPath)
        
        // Build initial menu
        buildMenu()
        
        // Start Background Monitoring
        startMonitoring()
    }
    
    func startMonitoring() {
        // Run immediately once
        self.updateState()
        
        // Then schedule every 1.5 seconds
        statusTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.updateState()
        }
    }
    
    func updateState() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            // 1. Check if process is running (fast)
            let isRunning = self.checkProcessRunning(processName: "yabai")
            
            // 2. Check layout (slower, requires IPC)
            var layout = "unknown"
            var isWorking = false
            
            if isRunning && !self.yabaiPath.isEmpty {
                // Try to query yabai
                let task = Process()
                task.launchPath = self.yabaiPath
                task.arguments = ["-m", "query", "--spaces", "--space"]
                
                let pipe = Pipe()
                task.standardOutput = pipe
                
                do {
                    try task.run()
                    // Wait with short timeout to prevent deadlocks? 
                    // Process.waitUntilExit() on background thread is safe.
                    task.waitUntilExit()
                    
                    if task.terminationStatus == 0 {
                        isWorking = true
                        let data = pipe.fileHandleForReading.readDataToEndOfFile()
                        if let output = String(data: data, encoding: .utf8) {
                            if output.contains("\"type\":\"bsp\"") || output.contains("\"type\": \"bsp\"") {
                                layout = "bsp"
                            } else if output.contains("\"type\":\"float\"") || output.contains("\"type\": \"float\"") {
                                layout = "float"
                            } else if output.contains("\"type\":\"stack\"") || output.contains("\"type\": \"stack\"") {
                                layout = "stack"
                            }
                        }
                    }
                } catch {
                    isWorking = false
                }
            }
            
            // Update Main Thread
            DispatchQueue.main.async {
                // let stateChanged = (self.yabaiIsRunning != isRunning) || 
                //                    (self.currentLayout != layout) || 
                //                    (self.yabaiIsWorking != isWorking)
                
                self.yabaiIsRunning = isRunning
                self.currentLayout = layout
                self.yabaiIsWorking = isWorking
                
                // Only rebuild if menu is NOT currently open to avoid flickering
                // Or if we really need to update status
                // We let 'menuNeedsUpdate' handle the actual redraw when user clicks
            }
        }
    }
    
    // NSMenuDelegate - Called when user clicks menu
    func menuNeedsUpdate(_ menu: NSMenu) {
        buildMenu()
    }
    
    // Find binary logic (unchanged mostly)
    func findYabaiBinary() {
        let bundledPaths = [
            Bundle.main.path(forResource: "yabai", ofType: ""),
            Bundle.main.bundlePath + "/Contents/MacOS/yabai",
            Bundle.main.bundlePath + "/Contents/Resources/yabai",
            FileManager.default.currentDirectoryPath + "/yabai-binary"
        ]
        
        for path in bundledPaths.compactMap({ $0 }) {
            if FileManager.default.fileExists(atPath: path) {
                yabaiPath = path
                print("Found bundled yabai at: \(path)")
                return
            }
        }
        
        let customPath = "/opt/homebrew/bin/yabai-tomodachi"
        if FileManager.default.fileExists(atPath: customPath) {
            yabaiPath = customPath
            print("Found custom yabai-tomodachi")
            return
        }
        
        let commonPaths = ["/opt/homebrew/bin/yabai", "/usr/local/bin/yabai", "/usr/bin/yabai"]
        for path in commonPaths {
             if FileManager.default.fileExists(atPath: path) {
                yabaiPath = path
                return
            }
        }

        // Last resort: which
        // We do this synchronously here because it's once at startup and fast (local fs)
        let whichTask = Process()
        whichTask.launchPath = "/bin/bash"
        whichTask.arguments = ["-c", "which yabai"]
        let whichPipe = Pipe()
        whichTask.standardOutput = whichPipe
        try? whichTask.run()
        whichTask.waitUntilExit()
        if let path = String(data: whichPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
            yabaiPath = path
        }
    }
    
    func buildMenu() {
        menu.removeAllItems()
        
        // Status / Toggle
        // Status Indicator (Passive - Text Only)
        if yabaiIsRunning {
             let statusItem = NSMenuItem(title: "Yabai: Running", action: nil, keyEquivalent: "")
             menu.addItem(statusItem)
             
             // Restart Command (Allowed in Passive Mode via IPC)
             menu.addItem(NSMenuItem(title: "Restart Yabai Service", action: #selector(restartYabai), keyEquivalent: "r"))
        } else {
             let statusItem = NSMenuItem(title: "Yabai: Stopped", action: #selector(showStartHelp), keyEquivalent: "")
             statusItem.toolTip = "Click for help on starting Yabai"
             menu.addItem(statusItem)
        }
        
        menu.addItem(NSMenuItem.separator())
        
        // Layout Actions - Use CACHED state
        if currentLayout == "bsp" {
            menu.addItem(NSMenuItem(title: "Switch to Float", action: #selector(setFloat), keyEquivalent: ""))
        } else {
            menu.addItem(NSMenuItem(title: "Switch to BSP", action: #selector(setBSP), keyEquivalent: ""))
        }

        menu.addItem(NSMenuItem(title: "Float Window...", action: #selector(floatSelectedWindow), keyEquivalent: ""))
        
        menu.addItem(NSMenuItem.separator())
        
        // Window Commands
        let windowMenu = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        let windowSubmenu = NSMenu()
        windowSubmenu.addItem(NSMenuItem(title: "Balance Windows", action: #selector(balanceWindows), keyEquivalent: ""))
        windowSubmenu.addItem(NSMenuItem(title: "Toggle Float", action: #selector(toggleFloat), keyEquivalent: ""))
        windowSubmenu.addItem(NSMenuItem(title: "Toggle Split", action: #selector(toggleSplit), keyEquivalent: ""))
        let toggleMaxItem = NSMenuItem(title: "Toggle Maximize", action: #selector(toggleMaximize), keyEquivalent: "f")
        toggleMaxItem.keyEquivalentModifierMask = [.command, .option]
        windowSubmenu.addItem(toggleMaxItem)
        windowSubmenu.addItem(NSMenuItem(title: "Toggle Native Fullscreen", action: #selector(toggleFullscreen), keyEquivalent: ""))
        windowSubmenu.addItem(NSMenuItem(title: "Center Window", action: #selector(centerWindow), keyEquivalent: ""))
        windowMenu.submenu = windowSubmenu
        menu.addItem(windowMenu)
        
        // Layout Commands
        let layoutMenu = NSMenuItem(title: "Advanced Layout", action: nil, keyEquivalent: "")
        let layoutSubmenu = NSMenu()
        layoutSubmenu.addItem(NSMenuItem(title: "Stack", action: #selector(setStack), keyEquivalent: ""))
        layoutSubmenu.addItem(NSMenuItem.separator())
        layoutSubmenu.addItem(NSMenuItem(title: "Rotate Layout 90°", action: #selector(rotateTree), keyEquivalent: ""))
        layoutSubmenu.addItem(NSMenuItem(title: "Mirror X-Axis", action: #selector(mirrorX), keyEquivalent: ""))
        layoutSubmenu.addItem(NSMenuItem(title: "Mirror Y-Axis", action: #selector(mirrorY), keyEquivalent: ""))
        layoutSubmenu.addItem(NSMenuItem.separator())
        layoutSubmenu.addItem(NSMenuItem(title: "Arrange Space (1 Top, Rest Bottom)", action: #selector(arrangeSpace), keyEquivalent: ""))
        layoutMenu.submenu = layoutSubmenu
        menu.addItem(layoutMenu)

        
        menu.addItem(NSMenuItem.separator())
        
        // Memories
        let memoryMenu = NSMenuItem(title: "Memories", action: nil, keyEquivalent: "")
        let memorySubmenu = NSMenu()
        memorySubmenu.addItem(NSMenuItem(title: "Capture Memory...", action: #selector(captureMemory), keyEquivalent: "s"))
        memorySubmenu.addItem(NSMenuItem.separator())
        
        let memories = memoryManager.listMemories()
        if memories.isEmpty {
            let emptyItem = NSMenuItem(title: "No saved memories", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            memorySubmenu.addItem(emptyItem)
        } else {
            for mem in memories {
                let item = NSMenuItem(title: mem, action: #selector(restoreMemory(_:)), keyEquivalent: "")
                item.representedObject = mem
                memorySubmenu.addItem(item)
            }
        }
        memoryMenu.submenu = memorySubmenu
        menu.addItem(memoryMenu)
        
        menu.addItem(NSMenuItem.separator())

        // Options
        let optionsMenu = NSMenuItem(title: "Options", action: nil, keyEquivalent: "")
        let optionsSubmenu = NSMenu()
        
        optionsSubmenu.addItem(NSMenuItem(title: "Toggle Edge Padding", action: #selector(togglePadding), keyEquivalent: ""))
        optionsSubmenu.addItem(NSMenuItem(title: "Toggle Window Gaps", action: #selector(toggleGaps), keyEquivalent: ""))
        optionsSubmenu.addItem(NSMenuItem.separator())
        optionsSubmenu.addItem(NSMenuItem(title: "Increase Gaps", action: #selector(increaseGaps), keyEquivalent: ""))
        optionsSubmenu.addItem(NSMenuItem(title: "Decrease Gaps", action: #selector(decreaseGaps), keyEquivalent: ""))
        optionsSubmenu.addItem(NSMenuItem.separator())
        optionsSubmenu.addItem(NSMenuItem(title: "Edit Config", action: #selector(editConfig), keyEquivalent: ""))
        optionsSubmenu.addItem(NSMenuItem(title: "Reload Config", action: #selector(reloadConfig), keyEquivalent: ""))
        optionsSubmenu.addItem(NSMenuItem(title: "Restart macOS Dock", action: #selector(restartDock), keyEquivalent: ""))
        optionsSubmenu.addItem(NSMenuItem.separator())
        optionsSubmenu.addItem(NSMenuItem(title: "Permissions Helper...", action: #selector(openPermissionsHelp), keyEquivalent: ""))
        
        optionsMenu.submenu = optionsSubmenu
        menu.addItem(optionsMenu)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
    }
    
    // Check Process (Safe for Background)
    func checkProcessRunning(processName: String) -> Bool {
        let task = Process()
        task.launchPath = "/usr/bin/pgrep"
        task.arguments = ["-x", processName]
        let pipe = Pipe()
        task.standardOutput = pipe
        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            return false
        }
    }

    // Actions
    
    @objc func restartYabai() {
        // Use the service restart command (IPC)
        runCommand("yabai --restart-service")
        showNotification("Restart Request Sent", "Signal sent to yabai service")
        
        // Wait and re-apply BSP
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            self.runCommand("yabai -m config layout bsp")
            self.runCommand("yabai -m space --balance")
        }
    }

    @objc func showStartHelp() {
        let alert = NSAlert()
        alert.messageText = "Yabai is Stopped"
        alert.informativeText = "Yabai-Tomodachi observes Yabai but does not manage it.\n\nPlease start Yabai from your terminal:\n\nyabai --start-service\n\nOr using brew services:\nbrew services start yabai"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Copy Command")
        
        if alert.runModal() == .alertSecondButtonReturn {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString("yabai --start-service", forType: .string)
        }
    }
    
    // Deprecated Actions (No-op or Help)
    @objc func stopYabai() { }
    @objc func startYabai() { }
    
    @objc func reloadConfig() {
        // We can treat reload as restart
        restartYabai()
    }
    
    @objc func setBSP() { runCommand("yabai -m space --layout bsp") }
    @objc func setFloat() { runCommand("yabai -m space --layout float") }
    @objc func setStack() { runCommand("yabai -m space --layout stack") }
    @objc func balanceWindows() { runCommand("yabai -m space --balance") }
    @objc func toggleFloat() { runCommand("yabai -m window --toggle float") }
    @objc func toggleFullscreen() { runCommand("yabai -m window --toggle native-fullscreen") }
    @objc func toggleSplit() { runCommand("yabai -m window --toggle split") }
    @objc func centerWindow() { runCommand("yabai -m window --grid 6:6:1:1:4:4") }
    @objc func toggleMaximize() { runCommand("yabai -m window --toggle zoom-fullscreen") }
    @objc func rotateTree() { runCommand("yabai -m space --rotate 90") }
    @objc func mirrorX() { runCommand("yabai -m space --mirror x-axis") }
    @objc func mirrorY() { runCommand("yabai -m space --mirror y-axis") }
    
    @objc func arrangeSpace() {
         let scriptPath = NSHomeDirectory() + "/.local/bin/yabai-arrange-space"
         if !FileManager.default.fileExists(atPath: scriptPath) {
             createArrangeScript(at: scriptPath)
         }
         runCommand(scriptPath)
    }
    
    func createArrangeScript(at path: String) {
        let content = """
#!/usr/bin/env sh
# Yabai-Tomodachi Arrange Script
windows=$(yabai -m query --windows --space | jq -r '.[].id')
window_count=$(echo "$windows" | wc -l | tr -d ' ')
if [ "$window_count" -lt 2 ]; then exit 1; fi
for window in $windows; do yabai -m window $window --toggle float; done
first_window=$(echo "$windows" | sed -n '1p')
yabai -m window $first_window --toggle float
second_window=$(echo "$windows" | sed -n '2p')
yabai -m window $second_window --toggle float
first_split=$(yabai -m query --windows --window $first_window | jq -r '."split-type"')
if [ "$first_split" = "vertical" ]; then yabai -m window $first_window --toggle split; fi
remaining_windows=$(echo "$windows" | tail -n +3)
if [ -n "$remaining_windows" ]; then
    yabai -m window $second_window --focus
    for window in $remaining_windows; do yabai -m window $window --toggle float; yabai -m window $window --warp $second_window; done
fi
yabai -m space --balance
"""
        try? content.write(toFile: path, atomically: true, encoding: .utf8)
        let chmod = Process()
        chmod.launchPath = "/bin/chmod"
        chmod.arguments = ["+x", path]
        try? chmod.run()
    }

    @objc func floatSelectedWindow() { runCommand("yabai -m window --toggle float") }
    @objc func togglePadding() { runCommand("yabai -m space --toggle padding") }
    @objc func toggleGaps() { runCommand("yabai -m space --toggle gap") }
    @objc func increaseGaps() { runCommand("yabai -m space --gap rel:5") }
    @objc func decreaseGaps() { runCommand("yabai -m space --gap rel:-5") }
    @objc func restartDock() { runCommand("killall Dock") }
    
    @objc func editConfig() {
        let home = NSHomeDirectory()
        let paths = ["\(home)/.yabairc", "\(home)/.config/yabai/yabairc"]
        for p in paths {
            if FileManager.default.fileExists(atPath: p) {
                NSWorkspace.shared.openFile(p)
                return
            }
        }
    }
    
    @objc func quit() { NSApplication.shared.terminate(self) }
    
    // Async Command Runner
    func runCommand(_ command: String) {
        // Run on background thread to prevent UI blocking
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            let fullCommand = command.replacingOccurrences(of: "yabai ", with: "'\(self.yabaiPath)' ")
            let task = Process()
            task.launchPath = "/bin/bash"
            task.arguments = ["-c", fullCommand]
            
            do {
                try task.run()
                // We don't wait here? Or we do? 
                // Since this is background thread, waiting is fine and ensures serialization.
                task.waitUntilExit() 
            } catch {
                print("Cmd failed: \(error)")
            }
        }
    }
    
    func showNotification(_ title: String, _ body: String) {
        print("[\(title)] \(body)")
    }
    
    @objc func openPermissionsHelp() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    
    // MARK: - Memory Actions
    @objc func captureMemory() {
        let alert = NSAlert()
        alert.messageText = "Capture Layout Memory"
        alert.informativeText = "Name this layout snapshot:"
        alert.alertStyle = .informational
        let text = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        alert.accessoryView = text
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        
        if alert.runModal() == .alertFirstButtonReturn {
            let name = text.stringValue
            if !name.isEmpty {
                memoryManager.captureSnapshot(name: name)
                buildMenu()
            }
        }
    }
    
    @objc func restoreMemory(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String {
            memoryManager.restoreSnapshot(name: name)
        }
    }
}

// MARK: - Memory Manager & Models

struct YabaiNode: Codable {
    let id: Int
    let splitType: String?
    let splitRatio: Float?
    let windows: [Int]?
    let firstChild: Box<YabaiNode>?
    let secondChild: Box<YabaiNode>?
    
    class Box<T: Codable>: Codable {
        let value: T
        init(_ value: T) { self.value = value }
        required init(from decoder: Decoder) throws { value = try T(from: decoder) }
        func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
    }
    
    enum CodingKeys: String, CodingKey {
        case id, windows
        case splitType = "split-type"
        case splitRatio = "split-ratio"
        case firstChild = "first-child"
        case secondChild = "second-child"
    }
}

struct SavedNode: Codable {
    let type: String // "split", "window"
    let splitType: String?
    let ratio: Float?
    let app: String?
    let left: Box<SavedNode>?
    let right: Box<SavedNode>?
    
    class Box<T: Codable>: Codable {
        let value: T
        init(_ value: T) { self.value = value }
        required init(from decoder: Decoder) throws { value = try T(from: decoder) }
        func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
    }
    
    static func from(_ node: YabaiNode, windowMap: [Int: YabaiWindow]) -> SavedNode {
        if let left = node.firstChild?.value, let right = node.secondChild?.value {
            return SavedNode(
                type: "split",
                splitType: node.splitType,
                ratio: node.splitRatio,
                app: nil,
                left: Box(SavedNode.from(left, windowMap: windowMap)),
                right: Box(SavedNode.from(right, windowMap: windowMap))
            )
        } else {
            // Leaf
            let winId = node.id
            if let win = windowMap[winId] {
                return SavedNode(type: "window", splitType: nil, ratio: nil, app: win.app, left: nil, right: nil)
            }
            return SavedNode(type: "empty", splitType: nil, ratio: nil, app: nil, left: nil, right: nil)
        }
    }
}

struct YabaiWindow: Codable {
    let id: Int
    let app: String
    let subrole: String?
    let isFloating: Bool
    
    enum CodingKeys: String, CodingKey {
        case id, app, subrole
        case isFloating = "is-floating"
    }
}

class MemoryManager {
    let yabaiPath: String
    let memoryDir: String
    
    init(yabaiPath: String) {
        self.yabaiPath = yabaiPath
        self.memoryDir = NSHomeDirectory() + "/.config/yabai-tomodachi/memories"
        try? FileManager.default.createDirectory(atPath: memoryDir, withIntermediateDirectories: true)
    }
    
    func listMemories() -> [String] {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: memoryDir) else { return [] }
        return files.filter { $0.hasSuffix(".json") }.map { $0.replacingOccurrences(of: ".json", with: "") }
    }
    
    func captureSnapshot(name: String) {
        let windows = fetchWindows()
        let windowMap = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
        
        let out = query("query --spaces --space")
        if let data = out.data(using: .utf8),
           let root = try? JSONDecoder().decode(YabaiNode.self, from: data) {
            
            let saved = SavedNode.from(root, windowMap: windowMap)
            let url = URL(fileURLWithPath: memoryDir + "/\(name).json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            try? encoder.encode(saved).write(to: url)
        } else {
            print("Failed to decode Yabai tree.")
            // Try fallback: Query windows and save as simple list?
            // No, user requested tree structure.
        }
    }
    
    func restoreSnapshot(name: String) {
        let url = URL(fileURLWithPath: memoryDir + "/\(name).json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONDecoder().decode(SavedNode.self, from: data) else { return }
        
        var available = fetchWindows().filter { !$0.isFloating }
        for w in available { syncRun("yabai -m window \(w.id) --toggle float") }
        
        _ = reconstruct(node: root, pool: &available)
        syncRun("yabai -m space --balance")
    }
    
    func reconstruct(node: SavedNode, pool: inout [YabaiWindow]) -> Int? {
        if node.type == "window" {
            // Find match
            if let idx = pool.firstIndex(where: { matchWindow($0, node) }) {
                let win = pool[idx]
                pool.remove(at: idx)
                syncRun("yabai -m window \(win.id) --toggle float")
                return win.id
            }
            if let idx = pool.indices.first {
                let win = pool[idx]
                pool.remove(at: idx)
                syncRun("yabai -m window \(win.id) --toggle float")
                return win.id
            }
            return nil
        } else if node.type == "split" {
            guard let leftNode = node.left?.value, let rightNode = node.right?.value else { return nil }
            
            let leftRep = reconstruct(node: leftNode, pool: &pool)
            if let validLeft = leftRep {
                let dir = (node.splitType == "vertical") ? "east" : "south"
                syncRun("yabai -m window \(validLeft) --insert \(dir)")
                
                let rightRep = reconstruct(node: rightNode, pool: &pool)
                if rightRep != nil, let r = node.ratio {
                    syncRun("yabai -m window \(validLeft) --ratio \(r)")
                }
                return validLeft
            }
        }
        return nil
    }
    
    func matchWindow(_ win: YabaiWindow, _ node: SavedNode) -> Bool {
        return node.app == nil || win.app == node.app
    }
    
    func fetchWindows() -> [YabaiWindow] {
        let out = query("query --windows --space")
        guard let data = out.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([YabaiWindow].self, from: data)) ?? []
    }
    
    func query(_ args: String) -> String {
        let task = Process()
        task.launchPath = yabaiPath
        task.arguments = ["-m"] + args.components(separatedBy: " ")
        let pipe = Pipe()
        task.standardOutput = pipe
        try? task.run()
        task.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
    
    func syncRun(_ cmd: String) {
        let fullCommand = cmd.replacingOccurrences(of: "yabai ", with: "'\(self.yabaiPath)' ")
        let task = Process()
        task.launchPath = "/bin/bash"
        task.arguments = ["-c", fullCommand]
        try? task.run()
        task.waitUntilExit()
        usleep(50000)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()