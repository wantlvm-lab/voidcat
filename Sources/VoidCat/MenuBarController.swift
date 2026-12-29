import AppKit
import SwiftUI
import Combine
import VoidCatCore

@MainActor
final class MenuBarController: NSObject {
    private let store: VoidStore
    private weak var panelController: EdgePanelController?
    private let statusItem: NSStatusItem
    private var cancellables: Set<AnyCancellable> = []
    private var isCatHidden: Bool = false
    private var displayedCatStyle: VoidCatStyle = .classicBlack
    private var headerPreviewCache: [VoidCatStyle: NSImage] = [:]
    private var statusIconCache: [VoidCatStyle: NSImage] = [:]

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
        displayedCatStyle = store.settings.catStyle
        button.image = cachedStatusIcon(for: displayedCatStyle)
        button.imagePosition = .imageLeading
        button.toolTip = L10n.brand(store.settings.language)
        updateBadgeTitle(count: store.items.count)
    }

    private func cachedStatusIcon(for style: VoidCatStyle) -> NSImage {
        if let cached = statusIconCache[style] { return cached }
        let image = style == .orangeTabby ? Self.makeOrangeMenuBarCatIcon() : Self.makeMenuBarCatIcon()
        statusIconCache[style] = image
        return image
    }

    private func cachedHeaderPreview(for style: VoidCatStyle) -> NSImage? {
        if let cached = headerPreviewCache[style] { return cached }
        let renderer = ImageRenderer(content: VoidCatStylePreview(style: style, size: CGSize(width: 22, height: 22)))
        renderer.scale = 2
        guard let preview = renderer.nsImage else { return nil }
        preview.size = NSSize(width: 22, height: 22)
        headerPreviewCache[style] = preview
        return preview
    }

    private func updateBadgeTitle(count: Int) {
        statusItem.button?.title = count > 0 ? " \(count)" : ""
    }

    private func observeStore() {
        // @Published emits on willSet, so reading store.items.count inside the sink
        // would see the previous value. Deliver on the next main-queue turn and use
        // deduplicated emitted values so vertical cat drags / unrelated settings never rebuild the menu.
        store.$items
            .map(\.count)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] count in
                self?.updateBadgeTitle(count: count)
                self?.rebuildMenu(itemCount: count)
            }
            .store(in: &cancellables)

        struct MenuAppearance: Equatable {
            let language: VoidLanguage
            let catStyle: VoidCatStyle
        }

        store.$settings
            .map { MenuAppearance(language: $0.language, catStyle: $0.catStyle) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] appearance in
                self?.rebuildMenu(language: appearance.language, catStyle: appearance.catStyle)
            }
            .store(in: &cancellables)

        store.$isShelfOpen
            .removeDuplicates()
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

    private func rebuildMenu(
        itemCount: Int? = nil,
        language: VoidLanguage? = nil,
        catStyle: VoidCatStyle? = nil,
        shelfOpen: Bool? = nil
    ) {
        let count = itemCount ?? store.items.count
        let language = language ?? store.settings.language
        let catStyle = catStyle ?? store.settings.catStyle
        let shelfOpen = shelfOpen ?? store.isShelfOpen
        func t(_ key: L10nKey) -> String { L10n.t(key, language: language) }

        if displayedCatStyle != catStyle {
            displayedCatStyle = catStyle
            statusItem.button?.image = cachedStatusIcon(for: catStyle)
        }

        let menu = NSMenu()
        menu.autoenablesItems = false

        // 1. Header
        let header = NSMenuItem(
            title: L10n.menuHeader(count: count, hidden: isCatHidden, language: language),
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        header.image = cachedHeaderPreview(for: catStyle)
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
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.5"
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

    static func snapshotMenuBarIcon(style: VoidCatStyle) -> NSImage {
        style == .orangeTabby ? makeOrangeMenuBarCatIcon() : makeMenuBarCatIcon()
    }

    /// Colored orange tabby icon; the classic skin keeps its monochrome template icon.
    private static func makeOrangeMenuBarCatIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let fur = NSColor(srgbRed: 0.955, green: 0.690, blue: 0.405, alpha: 1)
            let ink = NSColor(srgbRed: 0.345, green: 0.205, blue: 0.135, alpha: 1)
            let stripe = NSColor(srgbRed: 0.735, green: 0.405, blue: 0.190, alpha: 1)
            let cream = NSColor(srgbRed: 1.0, green: 0.955, blue: 0.855, alpha: 1)
            let pink = NSColor(srgbRed: 0.955, green: 0.665, blue: 0.625, alpha: 1)

            let head = NSBezierPath()
            head.move(to: NSPoint(x: 9, y: 2))
            head.curve(to: NSPoint(x: 2, y: 8), controlPoint1: NSPoint(x: 4, y: 2), controlPoint2: NSPoint(x: 2, y: 4.5))
            head.line(to: NSPoint(x: 2.5, y: 16.5))
            head.line(to: NSPoint(x: 6.5, y: 13.2))
            head.curve(to: NSPoint(x: 11.5, y: 13.2), controlPoint1: NSPoint(x: 8, y: 13.8), controlPoint2: NSPoint(x: 10, y: 13.8))
            head.line(to: NSPoint(x: 15.5, y: 16.5))
            head.line(to: NSPoint(x: 16, y: 8))
            head.curve(to: NSPoint(x: 9, y: 2), controlPoint1: NSPoint(x: 16, y: 4.5), controlPoint2: NSPoint(x: 14, y: 2))
            head.close()
            head.lineJoinStyle = .round
            fur.setFill()
            head.fill()
            cream.setStroke()
            head.lineWidth = 2.2
            head.stroke()
            ink.setStroke()
            head.lineWidth = 1.0
            head.stroke()

            pink.setFill()
            for x in [CGFloat(3.5), CGFloat(14.5)] {
                let ear = NSBezierPath()
                ear.move(to: NSPoint(x: x, y: 14.5))
                ear.line(to: NSPoint(x: x + (x < 9 ? 0.1 : -0.1), y: 11.5))
                ear.line(to: NSPoint(x: x + (x < 9 ? 2.0 : -2.0), y: 12.5))
                ear.close()
                ear.fill()
            }

            stripe.setStroke()
            let marks = NSBezierPath()
            marks.lineWidth = 1.1
            marks.lineCapStyle = .round
            for (x0, x1) in [(CGFloat(7.2), CGFloat(7.6)), (CGFloat(9), CGFloat(9)), (CGFloat(10.8), CGFloat(10.4))] {
                marks.move(to: NSPoint(x: x0, y: 13))
                marks.line(to: NSPoint(x: x1, y: 10.8))
            }
            marks.stroke()

            cream.setFill()
            NSBezierPath(ovalIn: NSRect(x: 6.2, y: 3.2, width: 5.6, height: 3.5)).fill()
            ink.setFill()
            NSBezierPath(ovalIn: NSRect(x: 5.0, y: 7.0, width: 1.8, height: 2.4)).fill()
            NSBezierPath(ovalIn: NSRect(x: 11.2, y: 7.0, width: 1.8, height: 2.4)).fill()
            NSColor(srgbRed: 0.875, green: 0.475, blue: 0.455, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 8.2, y: 5.2, width: 1.6, height: 1.1)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// Minimalist pitch-black VoidCat head silhouette template icon for the macOS menu bar.
    private static func makeMenuBarCatIcon() -> NSImage {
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
