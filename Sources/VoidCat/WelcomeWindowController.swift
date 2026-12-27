import AppKit
import SwiftUI
import VoidCatCore

/// Minimal one-time welcome window shown only on brand-new installs so first-time users
/// (and Mac App Store reviewers) immediately see where the edge-docked cat lives and how to use it.
@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    private let store: VoidStore
    private var window: NSWindow?

    init(store: VoidStore) {
        self.store = store
        super.init()
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        window.title = L10n.brand(store.settings.language)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        store.markOnboardingCompleted()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 470),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.delegate = self
        window.center()

        let hosting = NSHostingView(
            rootView: WelcomeView(store: store) { [weak self] in
                self?.store.markOnboardingCompleted()
                self?.window?.close()
            }
        )
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(NSSize(width: 430, height: 470))
        return window
    }
}

struct WelcomeView: View {
    @ObservedObject var store: VoidStore
    let onGetStarted: () -> Void

    private var language: VoidLanguage { store.settings.language }

    private func t(_ key: L10nKey) -> String {
        L10n.t(key, language: language)
    }

    var body: some View {
        VStack(spacing: 18) {
            // Hero cat emblem + title
            VStack(spacing: 10) {
                ZStack(alignment: .trailing) {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.94, green: 0.95, blue: 0.98),
                                    Color(red: 0.86, green: 0.88, blue: 0.93)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                    VoidCatStylePreview(
                        style: store.settings.catStyle,
                        size: CGSize(width: 82, height: 74)
                    )
                }
                .frame(width: 92, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 3)

                Text(t(.welcomeTitle))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)

                Text(t(.welcomeSubtitle))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)

            // 3 concise feature bullets
            VStack(alignment: .leading, spacing: 12) {
                featureRow(
                    symbol: "arrow.down.to.line.compact",
                    tint: .accentColor,
                    title: t(.welcomeStep1Title),
                    detail: t(.welcomeStep1Detail)
                )
                featureRow(
                    symbol: "square.stack.3d.up",
                    tint: Color(red: 0.25, green: 0.62, blue: 0.44),
                    title: t(.welcomeStep2Title),
                    detail: t(.welcomeStep2Detail)
                )
                featureRow(
                    symbol: "menubar.rectangle",
                    tint: Color(red: 0.85, green: 0.48, blue: 0.20),
                    title: t(.welcomeStep3Title),
                    detail: t(.welcomeStep3Detail)
                )
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
                    )
            )

            // Quick edge & CTA bar
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    edgeOptionButton(.left, title: t(.leftSide))
                    edgeOptionButton(.right, title: t(.rightSide))
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                )

                Spacer()

                Button {
                    onGetStarted()
                } label: {
                    Text(t(.welcomeStart))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.accentColor)
                        )
                        .shadow(color: Color.accentColor.opacity(0.28), radius: 5, y: 2)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(width: 430, height: 470)
        .background(Color(NSColor.windowBackgroundColor))
        .environment(\.layoutDirection, L10n.isRightToLeft(language) ? .rightToLeft : .leftToRight)
    }

    private func edgeOptionButton(_ side: VoidEdgeSide, title: String) -> some View {
        let selected = store.settings.edgeSide == side
        return Button {
            store.setEdgeSide(side)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? Color(NSColor.controlBackgroundColor) : Color.clear)
                        .shadow(color: Color.black.opacity(selected ? 0.14 : 0), radius: 1.5, y: 0.5)
                )
        }
        .buttonStyle(.plain)
    }

    private func featureRow(symbol: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(0.14))
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
