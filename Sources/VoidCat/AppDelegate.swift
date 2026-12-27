import AppKit
import VoidCatCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: VoidStore!
    private var panelController: EdgePanelController!
    private var menuBarController: MenuBarController!
    private var settingsWindowController: SettingsWindowController!
    private var screenshotWatcher: ScreenshotWatcher!
    private var clipboardImageWatcher: ClipboardImageWatcher!
    private var hotKeyManager: GlobalHotKeyManager!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let store = VoidStore()
        self.store = store

        let panelController = EdgePanelController(store: store)
        self.panelController = panelController

        let menuBarController = MenuBarController(store: store, panelController: panelController)
        self.menuBarController = menuBarController

        let settingsWindowController = SettingsWindowController(store: store)
        self.settingsWindowController = settingsWindowController
        store.onOpenSettings = { [weak settingsWindowController] in
            settingsWindowController?.show()
        }

        let watcher = ScreenshotWatcher { [weak store] url in
            store?.swallowFiles([url], silentIfDuplicate: true)
        }
        self.screenshotWatcher = watcher
        watcher.updateEnabled(store.settings.autoCatchScreenshots)

        let clipboardWatcher = ClipboardImageWatcher { [weak store] image in
            let formatter = DateFormatter()
            formatter.dateFormat = "HHmmss"
            let prefix = L10n.t(.screenshotPrefix, language: store?.settings.language ?? .system)
            let title = "\(prefix)-\(formatter.string(from: Date())).png"
            store?.swallowImage(image, preferredTitle: title)
        }
        clipboardWatcher.onNewGIF = { [weak store] data in
            store?.swallowGIF(data)
        }
        self.clipboardImageWatcher = clipboardWatcher
        clipboardWatcher.updateEnabled(store.settings.autoCatchScreenshots)

        let hotKeyManager = GlobalHotKeyManager()
        hotKeyManager.onToggleShelf = { [weak store, weak panelController] in
            guard let store else { return }
            if panelController?.isHidden == true {
                panelController?.show()
            }
            store.toggleShelf()
        }
        hotKeyManager.onSwallowClipboard = { [weak store] in
            store?.swallowClipboard()
        }
        self.hotKeyManager = hotKeyManager
        hotKeyManager.updateEnabled(store.settings.globalHotKeysEnabled)

        store.onSettingsChanged = { [weak watcher, weak clipboardWatcher, weak hotKeyManager] newSettings in
            watcher?.updateEnabled(newSettings.autoCatchScreenshots)
            clipboardWatcher?.updateEnabled(newSettings.autoCatchScreenshots)
            hotKeyManager?.updateEnabled(newSettings.globalHotKeysEnabled)
        }

        panelController.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        screenshotWatcher?.stop()
        clipboardImageWatcher?.stop()
        hotKeyManager?.stop()
    }
}
