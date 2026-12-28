import HostCore
import SwiftUI

/// Lists the phones that may connect, so they can be removed.
struct SettingsView: View {
    let host: PhoneHost
    let addPhone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Allowed iPhones").font(.headline)
            if host.phones.phones.isEmpty {
                Text("No iPhone can connect yet.").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(host.phones.phones) { phone in
                            row(phone)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
            if host.phones.hasSaveProblem {
                Text("The last change could not be saved in your Keychain, so it may be undone when Thumbdesk restarts.")
                    .foregroundStyle(.red)
            }
            Button("Add iPhone…", action: addPhone)
            Text("An iPhone is allowed for one network address. If your Mac’s address changes, for example on another Wi-Fi network or with Tailscale, allow the iPhone again there.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 420, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ phone: ApprovedPhone) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(phone.name)
                Text("Last used \(phone.lastUsed.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove") { host.remove(phone) }
                .accessibilityLabel("Remove \(phone.name)")
        }
        .padding(.vertical, 8)
    }
}
