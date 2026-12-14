import SwiftUI

struct PopoverActions {
    var openMatch: (String) -> Void
    var toggleWindow: () -> Void
    var reload: () -> Void
    var openSettings: () -> Void
    var quit: () -> Void
}

/// Üzerine gelince açık renkli arka plan (macOS menü satırı gibi). @State makrosu bu derleme ortamında yok: StateObject kullanılır.
private final class HoverFlag: ObservableObject { @Published var on = false }

private struct RowBody: View {
    let configuration: ButtonStyle.Configuration
    @StateObject private var hover = HoverFlag()
    var body: some View {
        configuration.label
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(hover.on || configuration.isPressed ? Color.primary.opacity(0.1) : .clear))
            .contentShape(Rectangle())
            .onHover { hover.on = $0 }
    }
}

private struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RowBody(configuration: configuration) }
}

struct PopoverView: View {
    let actions: PopoverActions
    @ObservedObject var live = LiveStore.shared
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var hk = HotKey.shared

    private func row(_ title: String, _ on: Binding<Bool>) -> some View {
        HStack { Text(title); Spacer(); Toggle(title, isOn: on).labelsHidden() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Canlı favori maçlar").font(.caption).foregroundStyle(.secondary)
            if live.items.isEmpty && live.recentFinished.isEmpty {
                Text("Şu an canlı maç yok").foregroundStyle(.secondary).padding(.vertical, 4)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(live.recentFinished) { f in
                            Button { actions.openMatch(f.url) } label: {
                                HStack {
                                    Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
                                    Text(f.short).fontWeight(.medium).monospacedDigit()
                                    Spacer()
                                    Text("MS").foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                            .buttonStyle(RowStyle())
                        }
                        ForEach(live.items.sorted { $0.fav && !$1.fav }) { m in
                            Button { actions.openMatch(m.url) } label: {
                                HStack {
                                    if m.fav { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption) }
                                    Text(m.short).fontWeight(.medium).monospacedDigit()
                                    Spacer()
                                    Text(m.detail).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                            .buttonStyle(RowStyle())
                        }
                    }
                }
                .frame(maxHeight: 170)
            }
            Divider()
            Picker("Tema", selection: $prefs.theme) {
                ForEach(AppTheme.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            row("Her zaman üstte", $prefs.alwaysOnTop)
            row("Mac bildirimleri", $prefs.notifyMac)
            row("Gol sesi", $prefs.goalSound)
            row("Dock'ta göster", $prefs.showDock)
            Divider()
            VStack(spacing: 0) {
                Button { actions.toggleWindow() } label: {
                    HStack { Text("Pencereyi göster/gizle"); Spacer(); Text(hk.display).foregroundStyle(.secondary) }
                }
                Button("Yenile") { actions.reload() }
                Button("Ayarlar…") { actions.openSettings() }
                Button("Çıkış") { actions.quit() }
            }
            .buttonStyle(RowStyle())
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(12)
        .frame(width: 300)
    }
}
