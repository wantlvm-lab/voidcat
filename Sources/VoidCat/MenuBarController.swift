import AppKit
import Combine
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
        button.toolTip = L10n.brand(store.settings.language)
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
            .sink { [weak self] settings in
                self?.rebuildMenu(settings: settings)
            }
            .store(in: &cancellables)

        store.$isShelfOpen
            .receive(on: DispatchQueue.main)
            .sink { [weak self] open in
                self?.rebuildMenu(shelfOpen: open)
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

    private func rebuildMenu(itemCount: Int? = nil, settings: VoidSettings? = nil, shelfOpen: Bool? = nil) {
        let count = itemCount ?? store.items.count
        let settings = settings ?? store.settings
        let shelfOpen = shelfOpen ?? store.isShelfOpen
        let language = settings.language
        func t(_ key: L10nKey) -> String { L10n.t(key, language: language) }

        let menu = NSMenu()
        menu.autoenablesItems = false

        // 1. Header
        let header = NSMenuItem(
            title: L10n.menuHeader(count: count, hidden: isCatHidden, language: language),
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        // 2. Primary actions
        menu.addItem(makeItem(
            title: shelfOpen ? t(.collapseShelf) : t(.openShelf),
            symbol: shelfOpen ? "tray" : "tray.full",
            action: #selector(handleToggleShelf),
            enabled: !isCatHidden
        ))
        menu.addItem(makeItem(
            title: t(.swallowClipboard),
            symbol: "doc.on.clipboard",
            action: #selector(handleSwallowClipboard)
        ))
        menu.addItem(makeItem(
            title: isCatHidden ? t(.showCat) : t(.hideCat),
            symbol: isCatHidden ? "eye" : "eye.slash",
            action: #selector(handleToggleCatVisibility)
        ))
        menu.addItem(makeItem(
            title: t(.openStorage),
            symbol: "folder",
            action: #selector(handleOpenStorageFolder)
        ))

        menu.addItem(.separator())

        // 3. Settings window (preferences live there, not inline in the menu)
        menu.addItem(makeItem(
            title: t(.settingsItem),
            symbol: "gearshape",
            action: #selector(handleOpenSettings),
            keyEquivalent: ","
        ))

        menu.addItem(.separator())

        // 4. Data management
        menu.addItem(makeItem(
            title: t(.clearVoid),
            symbol: "trash",
            action: #selector(handleClearVoid),
            enabled: count > 0
        ))

        menu.addItem(.separator())

        // 5. About & links
        menu.addItem(makeItem(
            title: t(.about),
            symbol: "info.circle",
            action: #selector(handleAbout)
        ))
        menu.addItem(makeItem(
            title: t(.githubHome),
            symbol: "link",
            action: #selector(handleOpenGitHub)
        ))

        menu.addItem(.separator())

        // 6. Quit (always isolated at the very bottom per macOS HIG)
        menu.addItem(makeItem(
            title: t(.quit),
            symbol: "xmark.circle",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        ))

        statusItem.menu = menu
        statusItem.button?.toolTip = L10n.brand(language)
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

    @objc private func handleOpenSettings() {
        store.onOpenSettings?()
    }

    @objc private func handleClearVoid() {
        store.clearVoid()
    }

    @objc private func handleAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let alert = NSAlert()
        let language = store.settings.language
        alert.messageText = L10n.brand(language)
        alert.informativeText = "\(L10n.versionLine(version: version, build: build, language: language))\n\n\(L10n.t(.aboutBody, language: language))\n\ngithub.com/wantlvm-lab/voidcat"
        alert.alertStyle = .informational
        if let appIcon = NSApp.applicationIconImage {
            alert.icon = appIcon
        }
        alert.addButton(withTitle: L10n.t(.ok, language: language))
        alert.addButton(withTitle: L10n.t(.openGitHub, language: language))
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
