import AppKit
import Combine
import ServiceManagement
import VoidCatCore

@MainActor
final class MenuBarController: NSObject {
    private let store: VoidStore
    private weak var panelController: EdgePanelController?
    private let statusItem: NSStatusItem
    private var cancellables: Set<AnyCancellable> = []
    private var isCatHidden: Bool = false

    private static let repoURL = URL(string: "https://github.com/wantlvm-lab/voidcat")!

    init(store: VoidStore, panelController: EdgePanelController? = nil) {
        self.store = store
        self.panelController = panelController
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        configureButton()
        rebuildMenu()
        observeStore()
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.image = makeMenuBarCatIcon()
        button.imagePosition = .imageLeading
        button.toolTip = "VoidCat 次元猫"
        updateBadgeTitle(count: store.items.count)
    }

    private func updateBadgeTitle(count: Int) {
        statusItem.button?.title = count > 0 ? " \(count)" : ""
    }

    private func observeStore() {
        // @Published emits on willSet, so reading store.items.count inside the sink
        // would see the previous value. Deliver on the next main-queue turn and use
        // the emitted array so the badge and menu header match the live count.
        store.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] items in
                self?.updateBadgeTitle(count: items.count)
                self?.rebuildMenu(itemCount: items.count)
            }
            .store(in: &cancellables)

        store.$settings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        store.$isShelfOpen
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)
    }

    private func makeItem(
        title: String,
        symbol: String,
        action: Selector?,
        keyEquivalent: String = "",
        checked: Bool? = nil,
        enabled: Bool = true
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = action == nil ? nil : self
        item.isEnabled = enabled
        if let checked {
            item.state = checked ? .on : .off
        }
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            item.image = img.withSymbolConfiguration(config)
        }
        return item
    }

    private func rebuildMenu(itemCount: Int? = nil) {
        let count = itemCount ?? store.items.count
        let menu = NSMenu()
        menu.autoenablesItems = false

        // 1. Header
        let statusSuffix = isCatHidden ? " · 已隐藏" : ""
        let header = NSMenuItem(
            title: "VoidCat 次元猫（\(count) 项\(statusSuffix)）",
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        // 2. Primary Actions
        menu.addItem(makeItem(
            title: store.isShelfOpen ? "收起次元袋" : "打开次元袋",
            symbol: store.isShelfOpen ? "tray" : "tray.full",
            action: #selector(handleToggleShelf),
            enabled: !isCatHidden
        ))

        menu.addItem(makeItem(
            title: "吞入剪贴板",
            symbol: "doc.on.clipboard",
            action: #selector(handleSwallowClipboard)
        ))

        menu.addItem(makeItem(
            title: isCatHidden ? "显示桌面小猫" : "暂时隐藏桌面小猫",
            symbol: isCatHidden ? "eye" : "eye.slash",
            action: #selector(handleToggleCatVisibility)
        ))

        menu.addItem(makeItem(
            title: "在访达中打开存储目录",
            symbol: "folder",
            action: #selector(handleOpenStorageFolder)
        ))

        menu.addItem(.separator())

        // 3. Preferences
        menu.addItem(makeItem(
            title: "自动吞入新截图（桌面 + 剪贴板）",
            symbol: "camera.viewfinder",
            action: #selector(handleToggleScreenshots),
            checked: store.settings.autoCatchScreenshots
        ))

        menu.addItem(makeItem(
            title: "点外部 / 拖走后自动收起",
            symbol: "arrow.down.right.and.arrow.up.left",
            action: #selector(handleToggleAutoCollapse),
            checked: store.settings.autoCollapse
        ))

        menu.addItem(makeItem(
            title: "吞吐音效",
            symbol: store.settings.soundEnabled ? "speaker.wave.2" : "speaker.slash",
            action: #selector(handleToggleSound),
            checked: store.settings.soundEnabled
        ))

        // Edge side submenu
        let edgeMenu = NSMenu()
        edgeMenu.addItem(makeItem(
            title: "屏幕左侧",
            symbol: "sidebar.left",
            action: #selector(handleEdgeLeft),
            checked: store.settings.edgeSide == .left
        ))
        edgeMenu.addItem(makeItem(
            title: "屏幕右侧",
            symbol: "sidebar.right",
            action: #selector(handleEdgeRight),
            checked: store.settings.edgeSide == .right
        ))

        let edgeParent = makeItem(
            title: "停靠边缘",
            symbol: store.settings.edgeSide == .left ? "sidebar.left" : "sidebar.right",
            action: nil
        )
        edgeParent.submenu = edgeMenu
        menu.addItem(edgeParent)

        menu.addItem(makeItem(
            title: "开机自动启动",
            symbol: "power",
            action: #selector(handleToggleLaunchAtLogin),
            checked: SMAppService.mainApp.status == .enabled
        ))

        menu.addItem(.separator())

        // 4. Data management
        menu.addItem(makeItem(
            title: "清空次元袋",
            symbol: "trash",
            action: #selector(handleClearVoid),
            enabled: count > 0
        ))

        menu.addItem(.separator())

        // 5. About & Links
        menu.addItem(makeItem(
            title: "关于 VoidCat",
            symbol: "info.circle",
            action: #selector(handleAbout)
        ))

        menu.addItem(makeItem(
            title: "GitHub 项目主页",
            symbol: "link",
            action: #selector(handleOpenGitHub)
        ))

        menu.addItem(.separator())

        // 6. Quit (always isolated at the very bottom per macOS HIG)
        menu.addItem(makeItem(
            title: "退出 VoidCat",
            symbol: "xmark.circle",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        ))

        statusItem.menu = menu
    }

    @objc private func handleToggleShelf() {
        guard !isCatHidden else { return }
        store.toggleShelf()
    }

    @objc private func handleSwallowClipboard() {
        store.swallowClipboard()
    }

    @objc private func handleToggleCatVisibility() {
        isCatHidden.toggle()
        if isCatHidden {
            panelController?.hide()
        } else {
            panelController?.show()
        }
        rebuildMenu()
    }

    @objc private func handleOpenStorageFolder() {
        let dir = store.persistence.storageDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func handleToggleScreenshots() {
        store.toggleAutoCatchScreenshots()
    }

    @objc private func handleToggleAutoCollapse() {
        store.setAutoCollapse(!store.settings.autoCollapse)
    }

    @objc private func handleToggleSound() {
        store.toggleSound()
    }

    @objc private func handleEdgeRight() {
        store.setEdgeSide(.right)
    }

    @objc private func handleEdgeLeft() {
        store.setEdgeSide(.left)
    }

    @objc private func handleToggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            store.showToast("需从 Applications 运行以启用自启")
        }
        rebuildMenu()
    }

    @objc private func handleClearVoid() {
        store.clearVoid()
    }

    @objc private func handleAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let alert = NSAlert()
        alert.messageText = "VoidCat 次元猫"
        alert.informativeText = "版本 \(version) (\(build))\n\n贴在屏幕边缘的黑猫临时中转站。\n拖进去即吞入，点开吐出缩略图，随取随拖。\n\n开源地址：github.com/wantlvm-lab/voidcat"
        alert.alertStyle = .informational
        if let appIcon = NSApp.applicationIconImage {
            alert.icon = appIcon
        }
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "打开 GitHub")
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            NSWorkspace.shared.open(Self.repoURL)
        }
    }

    @objc private func handleOpenGitHub() {
        NSWorkspace.shared.open(Self.repoURL)
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }

    /// Minimalist pitch-black VoidCat head silhouette template icon for the macOS menu bar.
    private func makeMenuBarCatIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath()
            // Cat head oval
            path.appendOval(in: NSRect(x: 2.5, y: 2.5, width: 13, height: 10.5))

            // Left pointed ear
            let lEar = NSBezierPath()
            lEar.move(to: NSPoint(x: 3.5, y: 10.0))
            lEar.line(to: NSPoint(x: 3.8, y: 16.5))
            lEar.line(to: NSPoint(x: 8.0, y: 12.0))
            lEar.close()
            path.append(lEar)

            // Right pointed ear
            let rEar = NSBezierPath()
            rEar.move(to: NSPoint(x: 10.0, y: 12.0))
            rEar.line(to: NSPoint(x: 14.2, y: 16.5))
            rEar.line(to: NSPoint(x: 14.5, y: 10.0))
            rEar.close()
            path.append(rEar)

            NSColor.black.setFill()
            path.fill()

            // Punch out deadpan eyes using clear blend mode
            NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
            NSBezierPath(ovalIn: NSRect(x: 5.0, y: 6.5, width: 3.0, height: 2.2)).fill()
            NSBezierPath(ovalIn: NSRect(x: 10.0, y: 6.5, width: 3.0, height: 2.2)).fill()

            return true
        }
        image.isTemplate = true
        return image
    }
}
