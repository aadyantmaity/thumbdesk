import HostCore
import SwiftUI

/// Lists the phones that may connect, so they can be removed, and keeps the Mac reachable.
struct SettingsView: View {
    @Bindable var awake: KeepAwake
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
                        // Only a few fit, and the old ones are those to remove.
                        ForEach(host.phones.phones.sorted { $0.lastUsed > $1.lastUsed }) { phone in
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
            Divider().padding(.vertical, 4)
            Toggle("Keep Mac awake while plugged in", isOn: $awake.isOn).font(.headline)
            Text("Your iPhone can’t wake a sleeping Mac. The screen can still turn off, and closing the lid still puts your Mac to sleep.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if awake.isOn, !awake.isPluggedIn {
                Text("Your Mac is on battery now, so it can still go to sleep.").font(.callout)
            }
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
