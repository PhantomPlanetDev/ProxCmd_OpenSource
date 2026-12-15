import SwiftUI

@main struct ProxCmdMobileApp: App {
    @State private var data: MobileData
    @State private var reader: MobileReader
    init() {
        let arguments = ProcessInfo.processInfo.arguments
#if DEBUG
        if arguments.contains("--mobile-ui-testing") || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            let index = arguments.firstIndex(of: "--mobile-test-id")
            let identifier = index.flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } ?? UUID().uuidString
            let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "MobileQA/" + identifier)
            let defaults = UserDefaults(suiteName: "ProxCmdMobile.QA." + identifier)!
            let state = MobileData(root: root, defaults: defaults)
            if arguments.contains("--mobile-fixtures") { try? state.installSampleData() }
            _data = State(initialValue: state)
            let testReader = MobileReader(hardwareAllowed: false)
            if arguments.contains("--mobile-terminal-stream-fixture") { testReader.injectMock() }
            _reader = State(initialValue: testReader)
            return
        }
#endif
        _data = State(initialValue: MobileData())
        _reader = State(initialValue: MobileReader())
    }
    var body: some Scene {
        WindowGroup {
            MobileShell().environment(data).environment(reader)
                .statusBarHidden(true)
                .preferredColorScheme(data.preferences.dark ? .dark : .light)
                .tint(Color("ThemeGreen"))
                .task { [data, reader] in
                    #if DEBUG
                    // Preview fixtures populate saved history; they do not create a live reader session.
#endif
                    reader.onActivity = { [weak data] event, profile, subject, technology, frequency in
                        data?.recordActivity(event, profile: profile, subject: subject, technology: technology, frequency: frequency)
                    }
                }
        }
    }
}

struct MobileShell: View {
    @Environment(MobileData.self) private var data
    @Environment(MobileReader.self) private var reader
    @Environment(\.scenePhase) private var scenePhase
    @State private var destination: MobileDestination = .home
    @State private var second: MobileDestination = .device
    @State private var drawer = false
    @State private var fullSidebarVisible = true
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @State private var slimMenuVisible = true
    @State private var menuAutoHide = MobileMenuAutoHide()
    @GestureState private var menuInteracting = false
    @State private var split = false
    @State private var initialized = false
    @State private var primaryPath = NavigationPath()
    @State private var secondaryPath = NavigationPath()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var edgeProgress: CGFloat = 0
    @State private var duoAutoSplit = MobileDuoAutoSplitState()
    @State private var activeOnRight = false
    @State private var duoPosture: MobileDuoPosture = .closed
    @State private var duoAngleDegrees: CGFloat?
    @State private var duoClosedSize: CGSize = .zero
    @State private var autoMorphEngaged = false
    @State private var duoRatioManuallyAdjusted = false
    @State private var splitFraction: CGFloat = 0.5
    @State private var terminalInput = ""
    @State private var secondaryInput = ""
    @FocusState private var editing: MobileInputFocus?

    private var layout: MobileWorkspaceSnapshot {
        MobileWorkspaceSnapshot(split: split, primary: destination.rawValue, secondary: second.rawValue,
                                primaryOnRight: split && activeOnRight, fraction: splitFraction)
    }

    private func startWorkspace() {
        guard !initialized else { return }
        initialized = true
        if let saved = data.preferences.savedWorkspace() {
            destination = saved.resolve(saved.primary) { data.canNavigate($0) }
            second = saved.resolve(saved.secondary) { data.canNavigate($0) }
            split = saved.split
            activeOnRight = saved.split && saved.primaryOnRight
            splitFraction = min(1, max(0, saved.fraction))
        } else {
            destination = data.preferences.initialDestination(readOnly: data.readOnly)
        }
        noteMenuActivity()
    }

    var body: some View {
        GeometryReader { safeGeometry in
            GeometryReader { geometry in
                let overlap = geometry.safeAreaInsets.bottom
                let size = CGSize(width: geometry.size.width, height: geometry.size.height + overlap)
                let display = MobileDuoDisplayGeometry(size: size, safe: safeGeometry.safeAreaInsets,
                    region: geometry.statusRegion, isPhone: UIDevice.current.userInterfaceIdiom == .phone)
                shell(display, keyboard: overlap)
                    .padding(.top, display.margins.top)
                    .padding(.leading, display.margins.leading)
                    .padding(.trailing, display.margins.trailing)
                    .padding(.bottom, max(0, display.margins.bottom - overlap))
                    .environment(\.expandedPhone, display.expandedPhone)
                    .environment(\.mobileOcclusion, display.region)
                    .coordinateSpace(name: "mobile.window")
            }
            .ignoresSafeArea(.container)
        }
        .font(.system(size: 14, design: .monospaced))
        .foregroundStyle(Color("ThemePrimary"))
        .background(Color("ThemeBackground"))
        .onAppear {
            startWorkspace()
            if data.isSampleData {
                if terminalInput.isEmpty { terminalInput = "hw version" }
                if secondaryInput.isEmpty { secondaryInput = "hw version" }
            }
        }
        .onChange(of: layout) { _, value in
            if initialized { data.preferences.saveWorkspace(value) }
        }
        .onChange(of: data.preferences.restoreWorkspace) { _, enabled in
            if enabled { data.preferences.saveWorkspace(layout) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { noteMenuActivity() }
            else {
                reader.stopSearch()
                if initialized { data.preferences.saveWorkspace(layout) }
                menuAutoHide.clear()
            }
        }
        .onChange(of: destination) { _, route in primaryPath = NavigationPath(); data.preferences.lastDestination = route.rawValue }
        .onChange(of: second) { _, _ in secondaryPath = NavigationPath() }
        .onChange(of: data.destinations) { _, visible in
            if !visible.contains(destination) { destination = .home }
            if !visible.contains(second) { second = .home }
        }
        .onChange(of: data.preferences.menuMode) { _, _ in
            drawer = false
            resetSidebar()
        }
        .onChange(of: data.preferences.autoHideMenu) { _, _ in resetSidebar() }
        .onChange(of: drawer) { _, _ in noteMenuActivity() }
        .onChange(of: voiceOverEnabled) { _, _ in noteMenuActivity() }
        .onChange(of: primaryPath) { _, _ in noteMenuActivity() }
        .onChange(of: menuInteracting) { _, _ in noteMenuActivity() }
        .task(id: menuAutoHide.deadline) { await retractIdleMenu() }
        .onChange(of: data.preferences.autoSplitOnDuoOpen) { _, enabled in if !enabled { duoAutoSplit.cancel() } }
        .onChange(of: reader.state) { _, state in
            if state == .connected, reader.transport == .wifi, let endpoint = reader.lastWiFiEndpoint {
                data.preferences.rememberWiFiEndpoint(endpoint)
            }
        }
        .onChange(of: data.readOnly) { _, value in
            if value {
                if reader.operation == "Key Check" || reader.operation == "Terminal" { reader.stopOperation() }
                if destination.requiresUnlockedWorkspace { destination = .home }
                if second.requiresUnlockedWorkspace {
                    second = .home
                    if split { split = false }
                }
            }
        }
        .alert("ProxCmd_", isPresented: Binding(get: { data.error != nil }, set: { if !$0 { data.error = nil } })) { Button("OK") { data.error = nil } } message: { Text(data.error ?? "") }
    }
    private func shell(_ display: MobileDuoDisplayGeometry, keyboard: CGFloat) -> some View {
        let workspaceSize = display.size
        let morphProgress = MobileDuoMorphProgress.value(angleDegrees: duoAngleDegrees,
            availableSize: workspaceSize, closedSize: duoClosedSize, posture: duoPosture)
        let slim = data.preferences.menuMode == .slim && slimMenuVisible
        let menuWidth: CGFloat = display.workspaceWidth >= 820 ? 208 : min(240, display.workspaceWidth - 48)
        let remainingWidth = display.workspaceWidth - menuWidth
        let tallSplit = split && workspaceSize.height > display.workspaceWidth * 1.1
        let permanent = data.preferences.menuMode == .full && remainingWidth >= 590 &&
            (tallSplit || !split || remainingWidth * min(splitFraction, 1 - splitFraction) >= 320)
        let autoWorkspace = autoMorphEngaged || (data.preferences.autoSplitOnDuoOpen && display.isPhone)
        let currentOnRight = split && activeOnRight
        let keyboardMode = data.preferences.keyboardMode ?? display.expandedPhone
        let focused = keyboard > 90 && keyboardMode ? editing?.pane : nil
        let showSidebar = permanent && fullSidebarVisible && focused == nil
        return VStack(spacing: 0) {
            header(permanent: permanent && focused == nil, display: display)
                .zIndex(1)
            HStack(spacing: 0) {
                if slim { iconRail.frame(width: 48) }
                if showSidebar { sidebar.frame(width: menuWidth) }
                Group {
                    if split {
                        MobileSplitWorkspace(first: currentOnRight ? $second : $destination,
                                             second: currentOnRight ? $destination : $second,
                                             fraction: $splitFraction,
                                             destinations: data.destinations,
                                             revealProgress: autoMorphEngaged ? MobileDuoMorphProgress.revealFraction(progress: morphProgress) : 1,
                                             revealsFirst: currentOnRight,
                                             duoAutoUnfolding: currentOnRight && (autoMorphEngaged || duoAutoSplit.pendingOpen),
                                             compactSelectors: autoWorkspace,
                                             closedWorkspaceSize: duoClosedSize,
                                             leadingRailWidth: slim ? 48 : 0,
                                             excludedLeadingHeight: autoWorkspace ? display.headerHeight : 0,
                                             keyboardOverlap: keyboard,
                                             editingFirst: focused.map { ($0 == .primary) != currentOnRight },
                                             sidebarWidth: permanent && fullSidebarVisible && focused != nil ? menuWidth : 0,
                                             onManualResize: { duoRatioManuallyAdjusted = true },
                                             firstContent: {
                                                 pane(primary: !currentOnRight, menuWidth: menuWidth, permanent: showSidebar)
                                             }, secondContent: {
                                                 pane(primary: currentOnRight, menuWidth: menuWidth, permanent: showSidebar)
                                             })
                    } else {
                        pane(primary: true, menuWidth: menuWidth, permanent: showSidebar)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
            .overlay(alignment: .leading) {
                if (!permanent || focused != nil) && (drawer || edgeProgress > 0) {
                    ZStack(alignment: .leading) {
                        Button { drawer = false } label: { Color.black.opacity(0.35) }.buttonStyle(.plain).accessibilityLabel("Close navigation").accessibilityIdentifier("navigation.close")
                        sidebar.frame(width: menuWidth)
                            .offset(x: drawer ? 0 : edgeProgress - menuWidth)
                    }.padding(.top, display.headerHeight)
                }
            }
            .modifier(MobileDuoHingeObserver { posture, angle in
                duoPosture = posture
                duoAngleDegrees = angle
                duoAutoSplit.observe(posture, enabled: data.preferences.autoSplitOnDuoOpen)
                if posture == .closed {
                    duoClosedSize = workspaceSize
                    if autoMorphEngaged { split = false }
                    autoMorphEngaged = false
                    duoRatioManuallyAdjusted = false
                } else {
                    engageDuoSplitIfReady(availableWidth: display.workspaceWidth,
                        progress: MobileDuoMorphProgress.value(angleDegrees: angle,
                            availableSize: workspaceSize, closedSize: duoClosedSize, posture: posture))
                }
            })
            .onAppear {
                if duoClosedSize == .zero { duoClosedSize = workspaceSize }
                if duoPosture == .closed {
                    duoAutoSplit.observe(.closed, enabled: data.preferences.autoSplitOnDuoOpen)
                }
            }
            .onChange(of: workspaceSize) { _, _ in
                if duoAngleDegrees == nil && display.isPhone && data.preferences.autoSplitOnDuoOpen {
                    if display.expandedPhone && min(duoClosedSize.width, duoClosedSize.height) < 600 && duoPosture == .closed {
                        duoPosture = .transitional
                        duoAutoSplit.observe(.transitional, enabled: true)
                    } else if !display.expandedPhone && duoPosture == .transitional {
                        duoPosture = .closed
                        duoAutoSplit.observe(.closed, enabled: true)
                        split = false
                        autoMorphEngaged = false
                    }
                }
                engageDuoSplitIfReady(availableWidth: display.workspaceWidth,
                    progress: MobileDuoMorphProgress.value(angleDegrees: duoAngleDegrees,
                        availableSize: workspaceSize, closedSize: duoClosedSize, posture: duoPosture))
            }
    }
    private func engageDuoSplitIfReady(availableWidth: CGFloat, progress: CGFloat) {
        if split {
            guard autoMorphEngaged else { return }
            if duoPosture != .open && progress < 0.5 {
                split = false
                autoMorphEngaged = false
                duoRatioManuallyAdjusted = false
                duoAutoSplit.rearmDuringTransition(enabled: data.preferences.autoSplitOnDuoOpen)
            } else if !duoRatioManuallyAdjusted {
                let next = MobileDuoMorphProgress.viewOneFraction(
                    targetPercent: data.preferences.duoViewOnePercent)
                if abs(splitFraction - next) > 0.001 { splitFraction = next }
            }
            return
        }
        let available = Set(data.destinations.filter { data.canNavigate($0) })
        let plan = MobileDuoPanePlan.resolve(current: destination,
                                             preferred: data.preferences.duoDefaultDestination,
                                             secondView: data.preferences.duoSecondView,
                                             available: available)
        let canReveal = MobileDuoMorphProgress.canSplit(
            progress: progress, availableWidth: availableWidth)
        guard duoAutoSplit.consumeIfReady(enabled: data.preferences.autoSplitOnDuoOpen,
                                          expanded: canReveal,
                                          planAvailable: plan != nil), let plan else { return }
        activeOnRight = plan.second == destination
        splitFraction = MobileDuoMorphProgress.viewOneFraction(
            targetPercent: data.preferences.duoViewOnePercent)
        autoMorphEngaged = true
        duoRatioManuallyAdjusted = false
        second = activeOnRight ? plan.first : plan.second
        split = true
    }
    private func header(permanent: Bool, display: MobileDuoDisplayGeometry) -> some View {
        HStack(spacing: display.headerSpace < 390 ? 3 : 8) {
            Button {
                if data.preferences.menuMode == .slim {
                    slimMenuVisible.toggle()
                } else if permanent { fullSidebarVisible.toggle(); drawer = false } else { drawer.toggle() }
                noteMenuActivity()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: display.headerIconSize + 2, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel((data.preferences.menuMode == .slim ? slimMenuVisible : (permanent ? fullSidebarVisible : drawer)) ? "Hide navigation" : "Show navigation")
            .accessibilityIdentifier("navigation.drawer")
            Text(display.headerSpace < 640 ? "ProxCmd_ OS" : "ProxCmd_ Open Source")
                .font(.system(size: display.headerTitleSize, weight: .bold, design: .monospaced))
                .foregroundStyle(Color("ThemeOrange"))
                .lineLimit(1).minimumScaleFactor(0.72).layoutPriority(1)
            Spacer(minLength: 0)
            Circle().fill(reader.isConnected ? Color("ThemeGreen") : Color("ThemeOrange"))
                .frame(width: 10, height: 10)
                .accessibilityLabel(reader.isConnected ? "Connected" : "Disconnected")
            if display.headerSpace >= 470 {
                Text(headerStatus(for: display))
                    .font(.system(size: 13, design: .monospaced)).lineLimit(1)
            }
            Menu { Button(split ? "Standard-View" : "Split-View") {
                duoAutoSplit.cancel()
                autoMorphEngaged = false
                duoRatioManuallyAdjusted = false
                if !split { activeOnRight = false; splitFraction = 0.5 }
                split.toggle()
            } } label: {
                Image(systemName: split ? "rectangle" : "rectangle.split.2x1").font(.system(size: display.headerIconSize, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Workspace layout").accessibilityValue(split ? "Standard-View" : "Split-View").accessibilityIdentifier("workspace.mode")
            Button { data.readOnly.toggle() } label: {
                Image(systemName: data.readOnly ? "lock.fill" : "lock.open")
                    .font(.system(size: display.headerIconSize, weight: .medium))
                    .foregroundStyle(data.readOnly ? Color("ThemeGreen") : Color("ThemeOrange"))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(data.readOnly ? "Read-Only On" : "Read-Only Off").accessibilityIdentifier("safety.header")
        }
        .buttonStyle(.plain)
        .padding(.leading, display.headerLeadingPadding)
        .padding(.trailing, display.headerTrailingPadding)
        .frame(height: display.headerHeight)
        .background(Color("ThemeHeader"))
        .overlay(alignment: .bottom) { Color("ThemeBorder").frame(height: 1) }
    }
    private func headerStatus(for display: MobileDuoDisplayGeometry) -> String {
        guard reader.isConnected else { return "Disconnected" }
        let transport = reader.transport?.rawValue ?? "Connected"
        guard display.workspaceWidth >= 650 else { return transport }
        let name = reader.profile?.hardware.displayName ?? reader.name
        guard display.workspaceWidth >= 950, let profile = reader.profile else { return "\(transport) · \(name)" }
        return "\(transport) · \(name) · \(MobileClientIdentity.readerDisplay(profile, capabilities: MobileClientIdentity.connectedReaderCapabilities))"
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(data.destinations.filter { $0 != .settings }) { route in nav(route) }
                }.padding(.horizontal, 8).padding(.vertical, 8)
            }.accessibilityIdentifier("navigation.items")
            nav(.settings).padding(.horizontal, 8).padding(.bottom, 10)
            Divider().overlay(Color("ThemeBorder")).padding(.horizontal, 12)
            MobileSafetyControl().padding(.horizontal, 12).padding(.vertical, 16)
        }.buttonStyle(.plain).background(Color("ThemeSidebar"))
            .simultaneousGesture(menuInteractionGesture)
    }
    private func nav(_ route: MobileDestination) -> some View {
        Button { destination = route; drawer = false } label: {
            HStack(spacing: 8) {
                MobileRouteIcon(route: route).font(.system(size: 22)).frame(width: 24)
                Text(route.rawValue).font(.system(size: 14, weight: .medium, design: .monospaced)).lineLimit(1)
                if route.requiresUnlockedWorkspace && data.readOnly { Image(systemName: "lock.fill").font(.caption2) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).frame(height: 42)
                .foregroundStyle(destination == route ? Color("ThemeOrange") : Color("ThemeGreen"))
                .background(destination == route ? Color("ThemeSelectedBackground") : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(destination == route ? Color("ThemeSelectedBorder") : Color.clear)).contentShape(Rectangle())
        }.disabled(!data.canNavigate(route)).accessibilityIdentifier("navigation.\(route.id)")
    }
    private func pane(primary: Bool, menuWidth: CGFloat, permanent: Bool) -> some View {
        NavigationStack(path: primary ? $primaryPath : $secondaryPath) {
            MobileDestinationView(destination: primary ? destination : second,
                                  terminalInput: primary ? $terminalInput : $secondaryInput)
                .ignoresSafeArea(.container, edges: .horizontal)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar((primary ? primaryPath.isEmpty : secondaryPath.isEmpty) ? .hidden : .automatic, for: .navigationBar)
                .navigationDestination(for: MobileNavigationDestination.self) { navigationContent($0) }
                .overlay(alignment: .leading) {
                    if primary && primaryPath.isEmpty && data.preferences.menuMode != .slim && !permanent && !drawer {
                        Rectangle().fill(Color.clear).frame(width: 20).contentShape(Rectangle())
                            .gesture(DragGesture().onChanged { value in
                                guard value.translation.width > 0, abs(value.translation.height) < value.translation.width else { return }
                                edgeProgress = min(menuWidth, value.translation.width)
                            }.onEnded { _ in
                                if edgeProgress > 45 { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { drawer = true } }
                                edgeProgress = 0
                            })
                    }
                }

        }
        .environment(\.mobilePane, primary ? .primary : .secondary)
        .environment(\.mobileInputFocus, $editing)
        .ignoresSafeArea(.container, edges: .horizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    @ViewBuilder private func navigationContent(_ route: MobileNavigationDestination) -> some View {
        switch route {
        case .menu: MobileMenuCustomizationView()
        case .license:
            ScrollView {
                Text(Bundle.main.url(forResource: "LICENSE", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "License unavailable")
                    .font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.background(Color("ThemeSurface")).navigationTitle("Iceman License").navigationBarTitleDisplayMode(.inline)
        case .card(let id): MobileCardDetail(cardID: id)
        case .compare(let id): MobileCompareView(initialCardID: id)
        case .emulate: MobileEmulateView()
        case .key(let id):
            if let entry = data.vault.entries.first(where: { $0.id == id }) { MobileKeyDetail(entry: entry) }
        case .session(let id): MobileSessionDetail(id: id)
        }
    }
    private var iconRail: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(data.destinations.filter { $0 != .settings }) { route in railButton(route) }
                }
            }
            railButton(.settings)
            Button { data.readOnly.toggle() } label: {
                Image(systemName: data.readOnly ? "lock.fill" : "lock.open").frame(width: 44, height: 48)
                    .foregroundStyle(Color(data.readOnly ? "ThemeGreen" : "ThemeOrange"))
            }.accessibilityLabel(data.readOnly ? "Read-Only On" : "Read-Only Off")
        }.buttonStyle(.plain).background(Color("ThemeSidebar"))
            .simultaneousGesture(menuInteractionGesture)
            .overlay(alignment: .trailing) { Color("ThemeBorder").frame(width: 1) }
    }
    private func railButton(_ route: MobileDestination) -> some View {
        Button { destination = route } label: {
            MobileRouteIcon(route: route, size: 17).frame(width: 44, height: 44)
                .foregroundStyle(Color(destination == route ? "ThemeOrange" : "ThemeGreen"))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(destination == route ? Color("ThemeSelectedBorder") : Color.clear, lineWidth: 1)
                        .frame(width: 36, height: 36, alignment: .center)
                }
                .overlay(alignment: .bottomTrailing) {
                    if route.requiresUnlockedWorkspace && data.readOnly { Image(systemName: "lock.fill").font(.system(size: 9)).padding(3) }
                }
        }.disabled(!data.canNavigate(route)).accessibilityLabel(route.rawValue + (route.requiresUnlockedWorkspace && data.readOnly ? ", locked" : "")).accessibilityIdentifier("navigation." + route.id)
    }
    private var menuInteractionGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($menuInteracting) { _, active, _ in active = true }
            .onEnded { _ in noteMenuActivity() }
    }

    private func resetSidebar() {
        slimMenuVisible = true
        fullSidebarVisible = true
        noteMenuActivity()
    }

    private func noteMenuActivity() {
        if data.preferences.autoHideMenu { menuAutoHide.noteActivity() }
        else { menuAutoHide.clear() }
    }

    private func retractIdleMenu() async {
        guard let deadline = menuAutoHide.deadline else { return }
        try? await Task.sleep(for: .seconds(max(0, deadline - ProcessInfo.processInfo.systemUptime)))
        guard !Task.isCancelled, scenePhase == .active, menuAutoHide.deadline == deadline,
              menuAutoHide.shouldRetract(enabled: data.preferences.autoHideMenu,
                  interacting: menuInteracting || voiceOverEnabled || !primaryPath.isEmpty) else { return }
        drawer = false
        if data.preferences.menuMode == .slim { slimMenuVisible = false }
        if data.preferences.menuMode == .full { fullSidebarVisible = false }
        menuAutoHide.clear()
    }
}

struct MobileSafetyControl: View {
    @Environment(MobileData.self) private var data
    var body: some View {
        @Bindable var data = data
        VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: $data.readOnly) {
                HStack(spacing: 6) {
                    Image(systemName: data.readOnly ? "lock.fill" : "lock.open").frame(width: 16)
                    Text("Read-Only")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.9).layoutPriority(1)
                }
            }.accessibilityIdentifier("safety.sidebar")
            Text(data.readOnly ? "Protects against writes" : "Warning: Writes enabled").font(.system(size: 12, design: .monospaced)).lineLimit(1).foregroundStyle(data.readOnly ? Color("ThemeSecondary") : Color("ThemeOrange"))
        }
    }
}

struct MobilePageHeading: View {
    let page: MobileDestination
    init(_ page: MobileDestination) { self.page = page }
    var body: some View {
        Text(page.rawValue.uppercased())
            .font(.system(size: 18, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color("ThemeOrange"))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("page.heading")
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

struct MobileDestinationView: View {
    @Environment(MobileData.self) private var data
    let destination: MobileDestination
    @Binding var terminalInput: String

    var body: some View {
        Group {
            if !data.canNavigate(destination) {
                ContentUnavailableView("Read-Only protects this workflow", systemImage: "lock.fill", description: Text("Turn Read-Only off deliberately using the Read-Only control to access \(destination.rawValue). This alone never performs an operation."))
            } else {
                switch destination {
                case .home: MobileHomeView()
                case .scan: MobileScanView()
                case .library: MobileLibraryView()
                case .compare: MobileCompareView()
                case .terminal: MobileTerminalView(input: $terminalInput)
                case .settings: MobileSettingsView()
                case .device: MobileDeviceView()
                case .sessions: MobileSessionsView()
                case .keys: MobileKeyVaultView()
                case .emulate: MobileEmulateView()
                case .write: MobileWriteView()
                case .security: MobileSecurityView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle("")
        .background(Color("ThemeBackground"))
    }
}

struct MobileCard<Content: View>: View {
    let title: String
    let titleSuffix: String
    let content: Content
    init(title: String, titleSuffix: String = "", @ViewBuilder content: () -> Content) {
        self.title = title
        self.titleSuffix = titleSuffix
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                Text(title.uppercased()).foregroundStyle(Color("ThemeOrange"))
                if !titleSuffix.isEmpty {
                    Text(titleSuffix.uppercased()).foregroundStyle(Color("ThemeGreen"))
                }
            }.font(.system(size: 14, weight: .semibold, design: .monospaced))
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color("ThemeSurface"), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color("ThemeBorder")))
    }
}

struct MobileHomeView: View {
    @Environment(MobileData.self) private var data
    @Environment(MobileReader.self) private var reader
    @State private var connection = ConnectionTransport.ble
    @State private var wifiSetup = false
    @State private var wifiSSID = ""
    @State private var wifiPassword = ""
    var body: some View {
        @Bindable var preferences = data.preferences
        ScrollView {
            MobilePageHeading(.home)
            VStack(spacing: 8) {
                MobileCard(title: "Connection") {
                    Label(reader.state.rawValue, systemImage: reader.isConnected ? "checkmark.circle" : "circle")
                    Text(reader.name)
                    if reader.isConnected {
                        Text(reader.mock ? "Reader preview" : "PM5 identity verified").font(.callout)
                        Button("Disconnect", role: .destructive) { reader.disconnect() }
                            .buttonStyle(MobileTerminalHeaderButtonStyle(destructive: true))
                            .fixedSize(horizontal: true, vertical: false)
                        if reader.transport == .ble && !reader.mock {
                            Button("Set Up PM5 Wi-Fi") { wifiSetup = true; reader.refreshWiFiStatus() }
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Picker("Connection", selection: $connection) {
                                Text("BLE").tag(ConnectionTransport.ble)
                                Text("Wi-Fi").tag(ConnectionTransport.wifi)
                            }.pickerStyle(.segmented).frame(minWidth: 134)
                            VStack(spacing: 4) {
                                ForEach([ConnectionTransport.ble, .wifi], id: \.self) { option in
                                    Button { connection = option } label: {
                                        HStack {
                                            Text(option == .ble ? "BLE" : "Wi-Fi")
                                            if connection == option { Image(systemName: "checkmark") }
                                        }.frame(maxWidth: .infinity, minHeight: 36)
                                    }.accessibilityAddTraits(connection == option ? .isSelected : [])
                                }
                            }
                        }
                        if connection == .ble {
                            Text("Enable BLE on your PM5, then search here. An unbonded BWM does not need Bluetooth Settings pairing.").font(.caption)
                            Button(reader.searching ? "Stop Search" : "Search for PM5") { reader.searching ? reader.stopSearch() : reader.search() }.buttonStyle(.bordered)
                            ForEach(reader.peripherals) { peripheral in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(peripheral.name)
                                        Text(String(peripheral.id.uuidString.prefix(8)) + " · \(peripheral.signal) dBm").font(.caption)
                                    }
                                    Spacer(minLength: 4)
                                    Button("Verify & Connect") { reader.connectBLE(peripheral.id) }
                                        .buttonStyle(.bordered).disabled(reader.state == .connecting)
                                }
                            }
                        } else {
                            Text("Already on Wi-Fi").font(.headline)
                            if !preferences.recentWiFiEndpoints.isEmpty {
                                Menu("Recent PM5") {
                                    ForEach(preferences.recentWiFiEndpoints, id: \.self) { endpoint in
                                        Button(endpoint.host + ":" + String(endpoint.port)) {
                                            preferences.wifiHost = endpoint.host
                                            preferences.wifiPort = Int(endpoint.port)
                                        }
                                    }
                                }.accessibilityIdentifier("wifi.recent")
                            }
                            TextField("Hostname or IP address", text: $preferences.wifiHost).mobileInput().textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                            DisclosureGroup("Advanced connection") {
                                TextField("Port", value: $preferences.wifiPort, format: .number).mobileInput().keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                            }
                            Button(reader.state == .connecting ? "Connecting…" : "Connect") {
                                do { reader.connectWiFi(try MobileWiFiEndpoint(host: preferences.wifiHost, port: preferences.wifiPort)) }
                                catch { data.error = error.localizedDescription }
                            }.disabled(reader.state == .connecting).buttonStyle(.bordered)
                            if let recent = preferences.recentWiFiEndpoints.first {
                                Button("Reconnect to Last PM5") { reader.connectWiFi(recent) }
                                    .disabled(reader.state == .connecting)
                            }
                            Text("Enter the PM5's Wi-Fi IP address. To set up its Wi-Fi, connect over BLE first.").font(.caption)
                        }
                    }
                    if let error = reader.error { Text(error).foregroundStyle(Color("ThemeError")) }
                }
                MobileCard(title: "Client") {
                    identityField("Bundled Client", MobileClientIdentity.terminalDisplay)
                }
                MobileCard(title: "Reader", titleSuffix: readerCardSuffix) {
                    identityField("Status", reader.state.rawValue)
                    identityField("Device Firmware", reader.mock ? "Connect a reader to identify its firmware" :
                        (reader.profile.map { MobileClientIdentity.readerDisplay($0, capabilities: MobileClientIdentity.connectedReaderCapabilities) } ?? "Connect a reader to identify its firmware"))
                }
                MobileCard(title: "Dashboard") {
                    ViewThatFits(in: .horizontal) {
                        HStack { stat("Scans", data.activity.counts["scan"] ?? 0).fixedSize(); Spacer(); stat("Reads", data.activity.counts["read"] ?? 0).fixedSize(); Spacer(); stat("Saved", data.cards.count).fixedSize(); Spacer(); stat("Favorites", data.cards.filter(\.isFavorite).count).fixedSize() }
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            stat("Scans", data.activity.counts["scan"] ?? 0); stat("Reads", data.activity.counts["read"] ?? 0)
                            stat("Saved", data.cards.count); stat("Favorites", data.cards.filter(\.isFavorite).count)
                        }
                    }
                }
                MobileCard(title: "Recent activity") {
                    if data.activity.entries.isEmpty {
                        Text("No recent activity").foregroundStyle(Color("ThemeSecondary"))
                    } else {
                        ForEach(Array(data.activity.entries.prefix(8))) { activity in
                            HStack { Text(activity.event.capitalized); Spacer(); Text(activity.reader); Text(activity.date, style: .time).font(.caption) }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 16)
            .padding(.top, 6)
        }.onDisappear { reader.stopSearch() }
        .sheet(isPresented: $wifiSetup) {
            NavigationStack {
                Form {
                    Section("PM5 Wi-Fi") {
                        Text("Keep the PM5 connected over BLE while setting up its Wi-Fi.")
                        TextField("Network name", text: $wifiSSID).mobileInput().textInputAutocapitalization(.never)
                        SecureField("Network password", text: $wifiPassword).mobileInput()
                        DisclosureGroup("Advanced") {
                            TextField("Port", value: $preferences.wifiPort, format: .number).mobileInput().keyboardType(.numberPad)
                        }
                        Button("Set Up Wi-Fi") {
                            reader.configureWiFi(ssid: wifiSSID, password: wifiPassword, port: preferences.wifiPort)
                            wifiPassword = ""
                        }.disabled(wifiSSID.isEmpty || reader.operation != nil)
                    }
                    Section("Status") {
                        Text(reader.wifiStatus.state.rawValue)
                        if let ip = reader.wifiStatus.ip {
                            Text("PM5 Wi-Fi address: " + ip)
                            Button("Use This Address") {
                                preferences.wifiHost = ip
                                wifiSetup = false
                            }
                        }
                        Button("Refresh Status") { reader.refreshWiFiStatus() }.disabled(reader.operation != nil)
                        Text("Once connected to Wi-Fi, disconnect BLE and select Wi-Fi on Home to connect at this address.").font(.caption)
                    }
                }
                .navigationTitle("Set Up PM5 Wi-Fi")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { wifiPassword = ""; wifiSetup = false } } }
                .onDisappear { wifiPassword = "" }
            }
        }
    }
    private var readerCardSuffix: String {
        guard reader.isConnected else { return "" }
        let name = (reader.profile?.hardware.displayName ?? reader.name).lowercased()
        if name.contains("icopy") { return " - iCopy-X" }
        if name.contains("proxmark3") || name.contains("pm3") { return " - PM3" }
        if name.contains("proxmark5") || name.contains("pm5") { return " - PM5" }
        return ""
    }
    private func identityField(_ label: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { Text(label).fixedSize(); Spacer(); Text(value).fixedSize() }
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.caption).foregroundStyle(Color("ThemeSecondary"))
                if label == "Bundled Client" || label == "Device Firmware" {
                    Text(value).font(.system(size: 14, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.75)
                } else {
                    Text(value).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func stat(_ name: String, _ count: Int) -> some View { VStack { Text("\(count)").font(.title2.monospacedDigit()); Text(name).font(.caption) } }
}

struct MobileUnavailableWorkflow: View {
    let title: String
    let message: String
    var body: some View { ScrollView { MobileCard(title: title) { Text(message) }.padding(.horizontal, 8).padding(.vertical, 16) } }
}

struct MobileScanView: View {
    @Environment(MobileReader.self) private var reader
    @Environment(MobileData.self) private var data
    @State private var save = false
    @State private var name = ""
    @State private var type = "Card"
    @State private var custom = ""
    @State private var rawOutput = false
    @State private var showingScanTranscript = false
    @State private var blocks = false
    @State private var firstBlock = 0
    @State private var lastBlock = 2
    @State private var actionWidth: CGFloat = 130
    var body: some View {
        ScrollView {
            MobilePageHeading(.scan)
            VStack(spacing: 16) {
                MobileCard(title: "Scan") {
                    Text(reader.name).font(.callout)
                    if let operation = reader.operation {
                        Label(operation, systemImage: "antenna.radiowaves.left.and.right")
                        Button("Stop \(operation)", role: .cancel) { reader.stopOperation() }
                    } else {
                        HStack { Button("HF Scan") { reader.startScan(.hf) }; Button("LF Scan") { reader.startScan(.lf) } }.foregroundStyle(.white).buttonStyle(.borderedProminent).disabled(!reader.supportsCommands)
                    }
                    if !reader.supportsCommands { Text(reader.isConnected ? "The reader is not validated for this operation." : "Connect a compatible reader.").font(.callout) }
                }
                if let scan = reader.scan {
                    MobileCard(title: scan.technology ?? "No identified tag") {
                        LabeledContent("Band", value: scan.frequency == .hf ? "HF (13.56 MHz)" : "LF (125 kHz)")
                        Text(scan.primaryIdentifier ?? "Identifier unavailable").font(.body.monospaced()).textSelection(.enabled)
                        if reader.read != nil || reader.basicRead != nil { Text("Read complete"); Text("Only accessible data is represented; no key recovery or decryption.").font(.caption) }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: min(130, max(1, actionWidth))), spacing: 8)], spacing: 8) {
                            Button { reader.startRead() } label: { Text("Read Card").frame(maxWidth: .infinity, minHeight: 32) }
                                .disabled(!reader.supportsCommands || reader.operation != nil || reader.readUnavailableReason != nil)
                            if reader.supportsScanMemoryRead {
                                Button { blocks = true } label: { Text("Read Blocks").frame(maxWidth: .infinity, minHeight: 32) }.disabled(reader.operation != nil)
                                Button { reader.startScanMemoryRead(.dump) } label: { Text("Dump").frame(maxWidth: .infinity, minHeight: 32) }.disabled(reader.operation != nil)
                            }
                            Button { save = true } label: { Text("Save to Library").frame(maxWidth: .infinity, minHeight: 32) }
                                .disabled(scan.detection != .detected || scan.primaryIdentifier == nil || reader.operation != nil)
                            Button { showingScanTranscript = false; rawOutput = true } label: { Text("Raw Output").frame(maxWidth: .infinity, minHeight: 32) }
                        }
                        .buttonStyle(.borderedProminent).foregroundStyle(.white).controlSize(.regular)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { actionWidth = $0 }
                        if let reason = reader.readUnavailableReason { Text(reason).font(.caption) }
                        if let summary = reader.scanEvidence.summary { Text(summary).font(.callout) }
                        if !reader.scanEvidence.blockOutput.isEmpty {
                            ScrollView([.horizontal, .vertical]) {
                                Text(reader.scanEvidence.blockOutput).font(.caption.monospaced()).textSelection(.enabled)
                            }.frame(maxWidth: .infinity).frame(height: 150)
                        }
                        if let capture = reader.scanEvidence.capture {
                            Text("Retained dump blocks · Partial coverage").font(.caption)
                            ForEach(capture.regions) { region in
                                Text("Block \(region.address): " + region.bytes.map { String(format: "%02X", $0) }.joined(separator: " "))
                                    .font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                        if let error = reader.error { Text(error).font(.callout).foregroundStyle(Color("ThemeError")) }
                    }
                }
                if reader.scan == nil && !reader.scanRawOutput.isEmpty {
                    Button("Raw Output") { showingScanTranscript = false; rawOutput = true }.buttonStyle(.borderedProminent)
                }
            }.padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 16)
        }
        .sheet(isPresented: $save) {
            NavigationStack {
                Form { Group { 
                    TextField("Name", text: $name).mobileInput()
                    Picker("Tag Type", selection: $type) { ForEach(FormFactorCatalog.choices(in: data.cards), id: \.self) { Text($0) } }
                    if type == "Other" { TextField("Custom Tag Type", text: $custom).mobileInput() }

                } .modifier(MobilePanelRow())
}.navigationTitle("Save to Library")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { save = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") {
                        do {
                            guard let scan = reader.scan, let identifier = scan.primaryIdentifier, let technology = scan.technology else { return }
                            let tag = try FormFactorCatalog.resolve(selection: type, customValue: custom, cards: data.cards)
                            let card = SavedCard(id: UUID(), name: name, formFactor: tag, identity: PhysicalCardIdentity(technology: technology, frequency: scan.frequency, identifier: identifier), readInformation: reader.read, basicReadInformation: reader.basicRead, scanRawOutput: reader.scanEvidence.scanOutput, readRawOutput: reader.scanEvidence.readOutput, createdAt: .now, lastSeenAt: .now)
                            try data.save(card, profile: reader.mock ? nil : reader.profile)
                            if let capture = reader.scanEvidence.capture { try data.captureStore.save(capture, for: card) }
                            save = false
                        } catch { data.error = error.localizedDescription }
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                }
            }
        }
        .sheet(isPresented: $blocks) {
            NavigationStack {
                Form {
                    Stepper("First block: \(firstBlock)", value: $firstBlock, in: 0...255)
                        .onChange(of: firstBlock) { _, value in if lastBlock < value { lastBlock = value } }
                    Stepper("Last block: \(lastBlock)", value: $lastBlock, in: firstBlock...255)
                    Text("Reads the selected range without authentication. Protected blocks may be unavailable. Keep the same card on the antenna.")
                        .font(.callout)
                }.navigationTitle("Read Blocks")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { blocks = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("Read") {
                            blocks = false
                            reader.startScanMemoryRead(.blocks(first: firstBlock, last: lastBlock))
                        }.disabled(!reader.supportsScanMemoryRead || reader.operation != nil) }
                    }
            }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $rawOutput) {
            NavigationStack {
                VStack(spacing: 0) {
                    if !reader.scanEvidence.scanOutput.isEmpty && !reader.scanEvidence.readOutput.isEmpty {
                        Picker("Operation", selection: $showingScanTranscript) {
                            Text("Read").tag(false)
                            Text("Scan").tag(true)
                        }.pickerStyle(.segmented).padding()
                    }
                    ScrollView([.horizontal, .vertical]) {
                        let transcript = showingScanTranscript ? reader.scanEvidence.scanOutput : reader.scanRawOutput
                        Text(transcript.isEmpty ? "No client output captured." : transcript)
                            .font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(maxWidth: .infinity, alignment: .topLeading).padding()
                    }
                }.background(Color("ThemeBackground")).navigationTitle("Raw Output")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { rawOutput = false } }
                        ToolbarItem(placement: .primaryAction) { Button("Copy") { UIPasteboard.general.string = showingScanTranscript ? reader.scanEvidence.scanOutput : reader.scanRawOutput }
                                .disabled((showingScanTranscript ? reader.scanEvidence.scanOutput : reader.scanRawOutput).isEmpty) }
                    }
            }
        }
    }
}

struct MobileLibraryView: View {
    @Environment(MobileData.self) private var data
    @State private var search = ""
    @State private var filter = "All"
    @State private var newest = true
    var filtered: [SavedCard] {
        data.cards.filter { FormFactorCatalog.matches($0, filter: filter) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.identity.identifier.localizedCaseInsensitiveContains(search) || $0.identity.technology.localizedCaseInsensitiveContains(search)) }.sorted { newest ? $0.lastSeenAt > $1.lastSeenAt : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var body: some View {
        ScrollView {
            MobilePageHeading(.library)
            VStack(spacing: 8) {
                MobileCard(title: "Browse") {
                    TextField("Search Library", text: $search).mobileInput()
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 14, design: .monospaced))
                        .padding(8)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color("ThemeBorder")))
                    Menu {
                        ForEach(FormFactorCatalog.filters(in: data.cards), id: \.self) { choice in
                            Button(choice) { filter = choice }
                        }
                    } label: {
                        libraryMenuLabel("Tag Type", value: filter)
                    }
                    Menu {
                        Button("Recent") { newest = true }
                        Button("Name") { newest = false }
                    } label: {
                        libraryMenuLabel("Sort", value: newest ? "Recent" : "Name")
                    }
                }
                if filtered.isEmpty {
                    MobileCard(title: "No saved records") {
                        Text("Read a supported card and save it to Library. Offline records stay available without a reader.")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(Color("ThemeSecondary"))
                    }
                }
                ForEach(filtered) { card in
                    NavigationLink(value: MobileNavigationDestination.card(card.id)) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(card.name)
                                    if card.isFavorite { Image(systemName: "star.fill") }
                                }
                                .font(.system(size: 14, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color("ThemeGreen"))
                                Text(card.identity.technology)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(Color("ThemeSecondary"))
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color("ThemeGreen"))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color("ThemeSurface"), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color("ThemeBorder")))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
    }

    private func libraryMenuLabel(_ title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 4)
            Text(value)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10, weight: .semibold))
        }
        .font(.system(size: 13, design: .monospaced))
        .foregroundStyle(Color("ThemeGreen"))
        .padding(.horizontal, 8)
        .frame(minHeight: 32)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color("ThemeBorder")))
    }
}

struct MobileCardDetail: View {
    @Environment(MobileData.self) private var data
    let cardID: UUID
    @State private var importingDump = false
    @State private var linkingSession: UUID?
    var body: some View {
        if let card = data.cards.first(where: { $0.id == cardID }) {
            ScrollView {
                VStack(spacing: 16) {
                    MobileCard(title: card.name) {
                        LabeledContent("Tag Type", value: card.formFactor ?? "Unspecified")
                        LabeledContent("Technology", value: card.identity.technology)
                        LabeledContent("Frequency", value: card.identity.frequency.rawValue)
                        Text(card.identity.identifier).font(.body.monospaced()).textSelection(.enabled)
                        NavigationLink("Compare", value: MobileNavigationDestination.compare(card.id))
                        NavigationLink("Emulate", value: MobileNavigationDestination.emulate)
                        if !data.sessions.isEmpty {
                            Picker("Session", selection: $linkingSession) { Text("Select").tag(Optional<UUID>.none); ForEach(data.sessions) { Text($0.name).tag(Optional($0.id)) } }
                            Button("Link to Session") { do { if let linkingSession { try data.link(card, to: linkingSession) } } catch { data.error = error.localizedDescription } }.disabled(linkingSession == nil)
                        }
                        Button(card.isFavorite ? "Remove Favorite" : "Favorite", systemImage: card.isFavorite ? "star.fill" : "star") { do { try data.favorite(card) } catch { data.error = error.localizedDescription } }
                    }
                    if let read = card.readInformation {
                        MobileCard(title: "Read information") {
                            if let value = read.cardType { LabeledContent("Card type", value: value) }
                            if let value = read.memory { LabeledContent("Memory", value: value) }
                            if let value = read.securityState { LabeledContent("Security", value: value) }
                            if let value = read.configuration { LabeledContent("Configuration", value: value) }
                            ForEach(Array(read.decodedCredentials.enumerated()), id: \.offset) { _, value in Text("\(value.format) · FC \(value.facilityCode) · CN \(value.cardNumber)") }
                        }
                    }
                    MobileCard(title: "Captured data") {
                        if let words = card.hidReadInformation?.page0 { ForEach(Array(words.enumerated()), id: \.offset) { offset, word in LabeledContent("Block \(offset)", value: String(format: "%08X", word)) } }
                        else {
                            let captures = (try? data.captureStore.load(for: card)) ?? []
                            ForEach(captures) { capture in
                                Text(capture.coverage.rawValue + " card coverage")
                                ForEach(capture.regions) { region in
                                    LabeledContent("Block \(region.address)", value: region.bytes.map { String(format: "%02X", $0) }.joined(separator: " "))
                                }
                            }
                            if captures.isEmpty { Text("No captured blocks are attached to this record.") }
                        }
                        Button("Import Dump") { importingDump = true }
                        let artifacts = (try? data.artifactStore.artifacts(for: card.id)) ?? []
                        ForEach(artifacts) { artifact in Text(artifact.name + " · " + String(artifact.byteCount) + " bytes").font(.caption) }
                        DisclosureGroup("Raw Output") { Text(card.scanRawOutput + "\n" + card.readRawOutput).font(.caption.monospaced()).textSelection(.enabled) }
                    }
                }.padding(.horizontal, 8).padding(.vertical, 16)
            }.navigationTitle(card.name).toolbar(.visible, for: .navigationBar)
            .fileImporter(isPresented: $importingDump, allowedContentTypes: [.data, .json]) { result in
                do { let url = try result.get(); _ = try data.artifactStore.importDump(for: card, from: url, name: url.lastPathComponent); data.reload() }
                catch { data.error = error.localizedDescription }
            }
        }
    }
}

struct MobileCompareView: View {
    @Environment(MobileData.self) private var data
    @Environment(MobileReader.self) private var reader
    let initialCardID: UUID?
    @State private var first: UUID?
    @State private var second: UUID?

    private let fieldOrder = [
        "Tag Type", "Technology", "Frequency", "Chipset", "Physical Identifier",
        "Card Type", "Memory", "Application", "Security", "PM5 Classification",
        "Configuration", "E-purse", "Issuer Area", "Kd / Debit Key", "Kc / Credit Key"
    ]

    init(initialCardID: UUID? = nil) {
        self.initialCardID = initialCardID
        _first = State(initialValue: initialCardID)
    }

    var body: some View {
        GeometryReader { available in
            let rowPadding: CGFloat = available.size.width > 500 && available.size.height < 550 ? 0.75 : 0
            ScrollView {
                if initialCardID == nil { MobilePageHeading(.compare) }
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 4) {
                        comparisonPickers
                        Rectangle().fill(Color("ThemeGreen")).frame(height: 1)
                        if let a = data.cards.first(where: { $0.id == first }),
                           let b = data.cards.first(where: { $0.id == second }), a.id != b.id {
                            let fields = CardComparisonService.compare(a, b,
                                leftCapture: try? data.captureStore.load(for: a).first,
                                rightCapture: try? data.captureStore.load(for: b).first).fields
                            ForEach(fieldOrder, id: \.self) { name in
                                if let field = fields.first(where: { $0.name == name }) {
                                    comparisonColumns(field.name, field.left ?? "—", field.right ?? "—",
                                                      field.assessment.rawValue,
                                                      different: field.assessment == .different,
                                                      verticalPadding: rowPadding)
                                }
                            }
                        }
                    }
                    .frame(minWidth: 590, minHeight: max(0, available.size.height - 24), alignment: .topLeading)
                }
                .padding(8)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color("ThemeBorder")))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color("ThemeBackground"))
        .onChange(of: first) { _, _ in recordComparison() }
        .onChange(of: second) { _, _ in recordComparison() }
    }

    private var comparisonPickers: some View {
        HStack(spacing: 5) {
            Color.clear.frame(width: 140, height: 1)
            Color.clear.frame(width: 1, height: 1)
            comparisonMenu("First record", selection: $first).frame(width: 176, alignment: .leading)
            Color.clear.frame(width: 1, height: 1)
            comparisonMenu("Second record", selection: $second).frame(width: 176, alignment: .leading)
            Color.clear.frame(width: 1, height: 1)
            Color.clear.frame(width: 78, height: 1)
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .frame(height: 28)
    }

    private func comparisonMenu(_ title: String, selection: Binding<UUID?>) -> some View {
        Menu {
            ForEach(data.cards) { card in
                Button(card.name) { selection.wrappedValue = card.id }
            }
        } label: {
            HStack(spacing: 3) {
                Text(data.cards.first(where: { $0.id == selection.wrappedValue })?.name ?? "Select")
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .foregroundStyle(Color("ThemeGreen"))
        }
        .accessibilityLabel(title)
    }

    private func comparisonColumns(_ label: String, _ left: String, _ right: String,
                                   _ result: String, different: Bool = false,
                                   verticalPadding: CGFloat = 0) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text(label).frame(width: 140, alignment: .leading)
            Rectangle().fill(Color("ThemeBorder")).frame(width: 1)
            Text(left).frame(width: 176, alignment: .leading)
            Rectangle().fill(Color("ThemeBorder")).frame(width: 1)
            Text(right).frame(width: 176, alignment: .leading)
            Rectangle().fill(Color("ThemeBorder")).frame(width: 1)
            Text(result)
                .foregroundStyle(different ? Color.orange : Color("ThemeGreen"))
                .frame(width: 78, alignment: .leading)
        }
        .font(.system(size: 9.5, design: .monospaced))
        .foregroundStyle(Color("ThemeGreen"))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, verticalPadding)
        .textSelection(.enabled)
    }

    private func recordComparison() {
        guard let a = data.cards.first(where: { $0.id == first }),
              let b = data.cards.first(where: { $0.id == second }) else { return }
        data.recordComparison(a, b, profile: reader.mock ? nil : reader.profile)
    }
}
