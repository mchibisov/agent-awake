import SwiftUI

struct HotspotCard: View {
    @ObservedObject var hotspot: HotspotSettings

    var body: some View {
        SectionTitle(text: L10n.t("hotspot.title")).padding(.top, 4)
        Card {
            Row(title: L10n.t("hotspot.enable"), hint: L10n.t("hotspot.hint")) {
                Toggle(L10n.t("hotspot.enable"), isOn: Binding(get: { hotspot.enabled }, set: hotspot.setEnabled))
                    .labelsHidden().toggleStyle(PillToggle()).disabled(hotspot.savedName == nil || hotspot.busy)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let savedName = hotspot.savedName {
                    Label { Text(verbatim: savedName).lineLimit(1) } icon: { Image(systemName: "wifi") }
                } else {
                    Text(L10n.t("hotspot.setup")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !hotspot.networks.isEmpty {
                    Picker(L10n.t("hotspot.network"), selection: $hotspot.selection) {
                        Text(L10n.t("hotspot.choose")).tag("")
                        ForEach(hotspot.networks, id: \.self) { name in Text(verbatim: name).tag(name) }
                    }
                    .onChange(of: hotspot.selection) { _, _ in hotspot.password = "" }
                    SecureField(L10n.t("hotspot.password"), text: $hotspot.password)
                        .disabled(hotspot.selection.isEmpty)
                }
                HStack {
                    Button(L10n.t("hotspot.scan"), action: hotspot.scan)
                    if !hotspot.networks.isEmpty {
                        Button(L10n.t("hotspot.save"), action: hotspot.save).disabled(!hotspot.canSave)
                    }
                    Spacer()
                    if hotspot.busy { ProgressView().controlSize(.small) }
                    if hotspot.savedName != nil {
                        Button(L10n.t("hotspot.forget"), action: hotspot.forget)
                    }
                }
                .disabled(hotspot.busy)
                if let key = hotspot.message ?? hotspot.activity {
                    Text(L10n.t(key)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 11)).controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .onDisappear { hotspot.password = "" }
    }
}
