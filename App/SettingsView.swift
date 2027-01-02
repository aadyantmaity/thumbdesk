import HostCore
import SwiftUI

/// Lists the phones that may connect, so they can be removed, and keeps the Mac reachable.
struct SettingsView: View {
    @Bindable var awake: KeepAwake
    @Bindable var login: LoginItem
    @Bindable var updates: UpdateCheck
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
                Text("The last change could not be saved in your Keychain, so it may be undone when Lapkite restarts.")
                    .foregroundStyle(.red)
            }
            Button("Add iPhone…", action: addPhone)
            Text("An iPhone is allowed for one address. With Tailscale the address stays the same everywhere. On Wi-Fi it can change, and then you add the iPhone again.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Divider().padding(.vertical, 4)
            wifi
            Divider().padding(.vertical, 4)
            Toggle("Open Lapkite at login", isOn: $login.isOn).font(.headline)
            Text("After a restart, log in to your Mac first. Lapkite can’t open before that.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if login.needsApproval {
                Text("Lapkite is turned off under Login Items in System Settings.").font(.callout)
                Button("Open Login Items…", action: login.openSystemSettings)
            } else if login.hasFailed {
                Text("macOS could not save this. Try again.").foregroundStyle(.red)
            }
            Divider().padding(.vertical, 4)
            Toggle("Keep Mac awake while plugged in", isOn: $awake.isOn).font(.headline)
            Text("Your iPhone can’t wake a sleeping Mac. The screen can still turn off, and closing the lid still puts your Mac to sleep.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if awake.isOn, !awake.isPluggedIn {
                Text("Your Mac is on battery now, so it can still go to sleep.").font(.callout)
            }
            Divider().padding(.vertical, 4)
            Toggle("Check for new versions", isOn: $updates.isOn).font(.headline)
            Text("Asks GitHub once a day. A new version then shows in the menu, and nothing is installed by itself.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let version = updates.newVersion {
                Button("Get Lapkite \(version)…") { NSWorkspace.shared.open(UpdateCheck.page) }
            }
        }
        .padding(20)
        .frame(width: 420, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var wifi: some View {
        let state = host.networks.state
        Toggle(
            "Allow connections over this Wi-Fi",
            isOn: Binding(get: { state == .on }, set: { host.allowNetwork($0) })
        )
        .font(.headline)
        .disabled(state == .none || state == .unknown)
        Text("Only on Wi-Fi you trust, because the page is not encrypted there. Other networks stay off until you allow them. Tailscale doesn’t need this.")
            .font(.callout)
            .foregroundStyle(.secondary)
        if state == .none {
            Text("Your Mac is not on Wi-Fi now.").font(.callout)
        } else if state == .unknown {
            Text("Your Mac can’t recognize this network, so it can’t be allowed.").font(.callout)
        }
        if host.networks.others > 0 {
            Button("Forget Other Allowed Networks", action: host.forgetOtherNetworks)
        }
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
