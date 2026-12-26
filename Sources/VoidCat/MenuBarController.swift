import AppKit
import Combine
import ServiceManagement
import VoidCatCore

@MainActor
final class MenuBarController: NSObject {
    private let store: VoidStore
    private let statusItem: NSStatusItem
    private var cancellables: Set<AnyCancellable> = []

    init(store: VoidStore) {
        self.store = store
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

    private func rebuildMenu(itemCount: Int? = nil) {
        let count = itemCount ?? store.items.count
        let menu = NSMenu()

        let header = NSMenuItem(
            title: "VoidCat 次元猫（\(count) 项）",
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let toggleShelf = NSMenuItem(
            title: store.isShelfOpen ? "收起次元袋" : "打开次元袋",
            action: #selector(handleToggleShelf),
            keyEquivalent: "o"
        )
        toggleShelf.target = self
        menu.addItem(toggleShelf)

        let pasteItem = NSMenuItem(
            title: "吞入剪贴板",
            action: #selector(handleSwallowClipboard),
            keyEquivalent: "v"
        )
        pasteItem.target = self
        menu.addItem(pasteItem)

        menu.addItem(.separator())

        let screenshotItem = NSMenuItem(
            title: "自动吞入新截图（桌面 + 剪贴板）",
            action: #selector(handleToggleScreenshots),
            keyEquivalent: ""
        )
        screenshotItem.target = self
        screenshotItem.state = store.settings.autoCatchScreenshots ? .on : .off
        menu.addItem(screenshotItem)

        let autoCollapseItem = NSMenuItem(
            title: "点外部 / 拖走后自动收起",
            action: #selector(handleToggleAutoCollapse),
            keyEquivalent: ""
        )
        autoCollapseItem.target = self
        autoCollapseItem.state = store.settings.autoCollapse ? .on : .off
        menu.addItem(autoCollapseItem)

        let soundItem = NSMenuItem(
            title: "吞吐音效",
            action: #selector(handleToggleSound),
            keyEquivalent: ""
        )
        soundItem.target = self
        soundItem.state = store.settings.soundEnabled ? .on : .off
        menu.addItem(soundItem)

        // Edge side submenu
        let edgeMenu = NSMenu()
        let rightEdge = NSMenuItem(title: "屏幕右侧", action: #selector(handleEdgeRight), keyEquivalent: "")
        rightEdge.target = self
        rightEdge.state = store.settings.edgeSide == .right ? .on : .off
        edgeMenu.addItem(rightEdge)

        let leftEdge = NSMenuItem(title: "屏幕左侧", action: #selector(handleEdgeLeft), keyEquivalent: "")
        leftEdge.target = self
        leftEdge.state = store.settings.edgeSide == .left ? .on : .off
        edgeMenu.addItem(leftEdge)

        let edgeParent = NSMenuItem(title: "停靠边缘", action: nil, keyEquivalent: "")
        edgeParent.submenu = edgeMenu
        menu.addItem(edgeParent)

        let launchAtLogin = NSMenuItem(
            title: "开机自动启动",
            action: #selector(handleToggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLogin.target = self
        launchAtLogin.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(launchAtLogin)

        menu.addItem(.separator())

        let clearItem = NSMenuItem(
            title: "清空次元袋",
            action: #selector(handleClearVoid),
            keyEquivalent: ""
        )
        clearItem.target = self
        clearItem.isEnabled = count > 0
        menu.addItem(clearItem)

        let quitItem = NSMenuItem(
            title: "退出 VoidCat",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func handleToggleShelf() {
        store.toggleShelf()
    }

    @objc private func handleSwallowClipboard() {
        store.swallowClipboard()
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
