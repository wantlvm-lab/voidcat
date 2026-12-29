import AppKit
import Combine
import ServiceManagement
import SwiftUI
import VoidCatCore

/// Tracks the system login-item state for the Settings window (macro-free ObservableObject).
@MainActor
final class LaunchAtLoginModel: ObservableObject {
    @Published var isEnabled: Bool = SMAppService.mainApp.status == .enabled

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool, onFailure: () -> Void) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled {
                try service.unregister()
            }
        } catch {
            onFailure()
        }
        refresh()
    }
}

/// Standard macOS Settings window (设置… / ⌘,). Reused across openings.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let store: VoidStore
    private let launchModel = LaunchAtLoginModel()
    private var window: NSWindow?
    private var cancellables: Set<AnyCancellable> = []

    static let repoURL = URL(string: "https://github.com/wantlvm-lab/voidcat")!

    init(store: VoidStore) {
        self.store = store
        super.init()
        // @Published fires on willSet; deliver on the next main turn and use the emitted value
        // so the window title follows the newly selected language.
        store.$settings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] settings in
                self?.applyTitle(language: settings.language)
            }
            .store(in: &cancellables)
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        launchModel.refresh()
        applyTitle(language: store.settings.language)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 745),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        let hosting = NSHostingView(rootView: SettingsView(store: store, launchModel: launchModel))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(NSSize(width: 540, height: 745))
        return window
    }

    private func applyTitle(language: VoidLanguage) {
        window?.title = L10n.t(.settingsTitle, language: language)
    }
}

struct SettingsView: View {
    @ObservedObject var store: VoidStore
    @ObservedObject var launchModel: LaunchAtLoginModel

    private var language: VoidLanguage { store.settings.language }

    private func t(_ key: L10nKey) -> String {
        L10n.t(key, language: language)
    }

    var body: some View {
        Form {
            Section {
                Picker(t(.language), selection: Binding(
                    get: { store.settings.language },
                    set: { store.setLanguage($0) }
                )) {
                    ForEach(VoidLanguage.allCases, id: \.self) { option in
                        Text(L10n.languagePickerTitle(option, uiLanguage: language)).tag(option)
                    }
                }

                Picker(t(.dockEdge), selection: Binding(
                    get: { store.settings.edgeSide },
                    set: { store.setEdgeSide($0) }
                )) {
                    Text(t(.leftSide)).tag(VoidEdgeSide.left)
                    Text(t(.rightSide)).tag(VoidEdgeSide.right)
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 7) {
                    Text(t(.catStyle))
                        .lineLimit(1)
                    HStack(spacing: 10) {
                        ForEach(VoidCatStyle.allCases, id: \.self) { style in
                            styleCard(style)
                        }
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text(t(.appearanceLanguage))
            }

            Section {
                Toggle(isOn: Binding(
                    get: { store.settings.autoCollapse },
                    set: { store.setAutoCollapse($0) }
                )) {
                    labeled(t(.autoCollapse), detail: t(.autoCollapseDetail))
                }

                Toggle(isOn: Binding(
                    get: { store.settings.autoDodgeWhenEmpty },
                    set: { store.setAutoDodgeWhenEmpty($0) }
                )) {
                    labeled(t(.autoDodgeWhenEmpty), detail: t(.autoDodgeWhenEmptyDetail))
                }

                Toggle(isOn: Binding(
                    get: { store.settings.autoCatchScreenshots },
                    set: { newValue in
                        store.setAutoCatchScreenshots(newValue)
                    }
                )) {
                    labeled(t(.autoCatch), detail: t(.autoCatchDetail))
                }

                if store.settings.autoCatchScreenshots && (VoidBookmark.isSandboxed || store.settings.screenshotDirectoryBookmark != nil) {
                    LabeledContent(t(.screenshotFolder)) {
                        HStack(spacing: 8) {
                            Text(store.authorizedScreenshotFolderName ?? t(.screenshotClipboardOnly))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button(t(.chooseFolderShort)) {
                                _ = store.requestScreenshotDirectoryAccess()
                            }
                        }
                    }
                }

                Toggle(isOn: Binding(
                    get: { store.settings.soundEnabled },
                    set: { newValue in
                        if newValue != store.settings.soundEnabled {
                            store.toggleSound()
                        }
                    }
                )) {
                    labeled(t(.sound), detail: t(.soundDetail))
                }

                Toggle(isOn: Binding(
                    get: { launchModel.isEnabled },
                    set: { newValue in
                        launchModel.setEnabled(newValue) {
                            store.showToast(L10n.t(.launchAtLoginFailed, language: store.settings.language))
                        }
                    }
                )) {
                    labeled(t(.launchAtLogin), detail: t(.launchAtLoginDetail))
                }
            } header: {
                Text(t(.behavior))
            }

            Section {
                LabeledContent(L10n.storedCount(store.items.count, language: language)) {
                    HStack(spacing: 8) {
                        Button(t(.openStorageShort)) {
                            openStorageFolder()
                        }
                        Button(t(.clearShort), role: .destructive) {
                            store.clearVoid()
                        }
                        .disabled(store.items.isEmpty)
                    }
                }
            } header: {
                Text(t(.storage))
            }

            Section {
                HStack {
                    Text(L10n.versionLine(version: Self.version, build: Self.build, language: language))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Link("GitHub", destination: SettingsWindowController.repoURL)
                }
                .font(.system(size: 12))
            }
        }
        .formStyle(.grouped)
        .environment(\.layoutDirection, L10n.isRightToLeft(language) ? .rightToLeft : .leftToRight)
        .frame(minWidth: 540, minHeight: 745)
    }

    private func styleCard(_ style: VoidCatStyle) -> some View {
        let selected = store.settings.catStyle == style
        let name = t(style == .orangeTabby ? .catOrangeTabby : .catClassicBlack)
        return Button {
            store.setCatStyle(style)
        } label: {
            HStack(spacing: 8) {
                ZStack(alignment: .trailing) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.93, green: 0.92, blue: 0.89), Color(red: 0.84, green: 0.83, blue: 0.80)],
                            startPoint: .top, endPoint: .bottom
                        ))
                    VoidCatStylePreview(style: style, size: CGSize(width: 54, height: 50))
                }
                .frame(width: 54, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Text(name)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.55))
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 1.6 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func labeled(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func openStorageFolder() {
        let dir = store.persistence.storageDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.5"
    }

    private static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }
}
