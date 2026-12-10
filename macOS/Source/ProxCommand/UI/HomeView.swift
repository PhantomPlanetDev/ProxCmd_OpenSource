import SwiftUI

struct HomeView: View {
    let connection: ConnectionModel
    @Bindable var preferences: AppPreferences
    let library: CardLibrary
    let history: DeviceHistory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var statsSelection = HomeStatsSelection.all

    private var selectedDevice: SavedDevice? {
        guard case .device(let identifier) = statsSelection else { return nil }
        return history.devices.first { $0.id == identifier }
    }

    private var dashboard: DeviceDashboard { history.dashboard(for: statsSelection) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeading("HOME")
                ConnectionControls(connection: connection)
                HomeReaderOverview(connection: connection)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        heading("DASHBOARD")
                        Picker("Stats", selection: $statsSelection) {
                            Text("All Devices").tag(HomeStatsSelection.all)
                            ForEach(history.availableFamilies, id: \.self) { family in
                                Text(family.badge ?? family.displayName)
                                    .tag(HomeStatsSelection.family(family))
                            }
                            if !history.devices.isEmpty { Divider() }
                            ForEach(history.devices) { device in
                                Text("Device: " + device.displayName)
                                    .tag(HomeStatsSelection.device(device.id))
                            }
                        }
                        .frame(maxWidth: 220)
                    }
                    if let selectedDevice {
                        Text(selectedDevice.displayName + (connection.deviceProfile.flatMap(history.device(for:))?.id == selectedDevice.id ? " · Connected" : " · Not connected"))
                            .foregroundStyle(TerminalTheme.secondary)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 24) {
                            dashboardMetrics
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)],
                                  alignment: .leading, spacing: 12) {
                            dashboardMetrics
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 8) {
                    heading("RECENT ACTIVITY")
                    if dashboard.recentActivity.isEmpty {
                        Text("No activity recorded yet.").foregroundStyle(TerminalTheme.secondary)
                    }
                    ForEach(dashboard.recentActivity) { activity in
                        let name = history.devices.first { $0.id == activity.deviceID }?.displayName ??
                            activity.deviceName ?? "Device"
                        HStack(spacing: 12) {
                            Text(activity.kind.title).frame(width: 100, alignment: .leading)
                            Text(name).foregroundStyle(TerminalTheme.secondary)
                            Spacer(minLength: 8)
                            Text(activity.date.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(TerminalTheme.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).fontWeight(.semibold).foregroundStyle(TerminalTheme.orange)
    }

    @ViewBuilder private var dashboardMetrics: some View {
        metric("Scans", dashboard.scans)
        metric("Reads", dashboard.reads)
        if statsSelection == .all {
            metric("Saved", library.cards.count)
            metric("Favorites", library.cards.filter(\.isFavorite).count)
        }
    }

    private func metric(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(value)).font(.system(size: 22, weight: .medium, design: .monospaced))
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: value)
            Text(title).foregroundStyle(TerminalTheme.secondary)
        }
    }
}
