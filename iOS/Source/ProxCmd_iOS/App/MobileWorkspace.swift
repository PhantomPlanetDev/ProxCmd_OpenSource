import SwiftUI
import UIKit

enum MobileMenuMode: String, CaseIterable {
    case full, slim, hidden
}

enum MobileNavigationDestination: Hashable {
    case menu, license, card(UUID), compare(UUID), emulate, key(UUID), session(UUID)
}

enum MobileSplitOrientation: String, CaseIterable, Sendable {
    case auto, horizontal, vertical
    var title: String {
        switch self {
        case .auto: "Auto"
        case .horizontal: "Horizontal — Top & Bottom"
        case .vertical: "Vertical — Side by Side"
        }
    }
    func resolved(size: CGSize, compactPhone: Bool, phoneLandscape: Bool, previous: Self?) -> Self {
        guard self == .auto else { return self }
        if compactPhone { return phoneLandscape ? .vertical : .horizontal }
        let aspect = size.width / max(1, size.height)
        if previous == .vertical { return aspect < 0.9 ? .horizontal : .vertical }
        if previous == .horizontal { return aspect > 1.1 ? .vertical : .horizontal }
        return aspect >= 1 ? .vertical : .horizontal
    }
}

enum MobileDuoPosture: Equatable {
    case closed, transitional, open
}

struct MobileDuoDisplayGeometry {
    let safeWidth: CGFloat
    let trailingInset: CGFloat
    let isPhone: Bool
    let topStatusProtection: CGFloat
    let isTall: Bool

    init(safeWidth: CGFloat, trailingInset: CGFloat, isPhone: Bool, topStatusProtection: CGFloat = 0, isTall: Bool = false) {
        self.safeWidth = safeWidth
        self.trailingInset = trailingInset
        self.isPhone = isPhone
        self.topStatusProtection = topStatusProtection
        self.isTall = isTall
    }

    var extendsBelowStatusArea: Bool { isPhone && trailingInset >= 70 }
    var workspaceWidth: CGFloat { safeWidth + (extendsBelowStatusArea ? trailingInset : 0) }
    var trailingSafeAreaStartX: CGFloat { safeWidth }
    var compactHeader: Bool { extendsBelowStatusArea && workspaceWidth < 600 }
    var compactTallHeader: Bool { extendsBelowStatusArea && isTall }
    var hasDuoHeader: Bool { isPhone && (extendsBelowStatusArea || topStatusProtection > 0) }
    var tallDuoHeader: Bool { hasDuoHeader && isTall }
    var headerHeight: CGFloat { hasDuoHeader ? 26 : 48 }
    var headerLeadingPadding: CGFloat { hasDuoHeader ? (workspaceWidth < 600 ? 24 : (isTall ? 50 : 60)) : 12 }
    var headerIconSize: CGFloat { hasDuoHeader ? 15 : 21 }
    var headerIconWidth: CGFloat { hasDuoHeader ? 28 : 36 }
    var headerTitleSize: CGFloat { hasDuoHeader ? 18 : 23 }
    var headerDotSize: CGFloat { hasDuoHeader ? 7 : 11 }
    var headerContentLift: CGFloat { hasDuoHeader ? -3 : 0 }
    var singlePaneTopLift: CGFloat {
        if tallDuoHeader && !extendsBelowStatusArea { return 0 }
        return compactTallHeader ? (compactHeader ? 16 : 58) : 0
    }
    // The trailing safe-area boundary is derived from the current window geometry,
    // rather than fixed to a Duo screen position.
    var headerTrailingPadding: CGFloat { max(extendsBelowStatusArea ? max(0, trailingInset - 10) : 0, topStatusProtection) }
    var actionTrailingPadding: CGFloat { max(extendsBelowStatusArea ? max(0, trailingInset - 7) : 0, topStatusProtection) }
}

struct MobileDuoMorphProgress {
    static func value(angleDegrees: CGFloat?, availableWidth: CGFloat, closedWidth: CGFloat,
                      posture: MobileDuoPosture) -> CGFloat {
        if posture == .closed { return 0 }
        guard closedWidth > 0 else { return 0 }
        let space = min(1, max(0, (availableWidth - closedWidth) / max(1, closedWidth - 60)))
        guard let angleDegrees else { return space }
        return min(space, min(1, max(0, angleDegrees / 180)))
    }

    static func value(angleDegrees: CGFloat?, availableSize: CGSize, closedSize: CGSize,
                      posture: MobileDuoPosture) -> CGFloat {
        if posture == .closed { return 0 }
        guard closedSize.width > 0, closedSize.height > 0 else { return 0 }
        let widthGrowth = (availableSize.width - closedSize.width) / max(1, closedSize.width - 60)
        let heightGrowth = (availableSize.height - closedSize.height) / max(1, closedSize.height - 60)
        let space = min(1, max(0, widthGrowth, heightGrowth))
        guard let angleDegrees else { return space }
        return min(space, min(1, max(0, angleDegrees / 180)))
    }

    static func canSplit(progress: CGFloat, availableWidth: CGFloat) -> Bool {
        progress >= 0.5 && availableWidth >= 2 * 160 + 16
    }

    static func viewOneFraction(targetPercent: Int) -> CGFloat {
        MobileDuoSplitRatio.fraction(targetPercent)
    }

    static func revealFraction(progress: CGFloat) -> CGFloat {
        min(1, max(0, (progress - 0.5) / 0.4))
    }

    static func expandingCurrentLength(heldLength: CGFloat, targetLength: CGFloat,
                                       availableLength: CGFloat, revealProgress: CGFloat) -> CGFloat {
        let held = max(0, heldLength)
        let growth = max(0, targetLength - held) * min(1, max(0, revealProgress))
        return min(max(0, availableLength), held + growth)
    }
}

enum MobileDuoSecondView: String, CaseIterable {
    case terminal, currentlyOpenView

    var title: String {
        switch self {
        case .terminal: "Terminal"
        case .currentlyOpenView: "Currently Open View"
        }
    }
}

enum MobileDuoDefaultSplit: String, CaseIterable {
    case equal, companionSmall, companionLarge

    var title: String {
        switch self {
        case .equal: "50 / 50"
        case .companionSmall: "30 / 70"
        case .companionLarge: "70 / 30"
        }
    }
    var fraction: CGFloat {
        switch self {
        case .equal: 0.5
        case .companionSmall: 0.3
        case .companionLarge: 0.7
        }
    }
}

enum MobileDuoSplitRatio {
    static let defaultViewOnePercent = 40
    static func clamped(_ percent: Int) -> Int { min(70, max(30, percent)) }
    static func fraction(_ percent: Int) -> CGFloat { CGFloat(clamped(percent)) / 100 }
    static func legacyPercent(_ raw: String?) -> Int? {
        raw.flatMap(MobileDuoDefaultSplit.init(rawValue:)).map { Int(($0.fraction * 100).rounded()) }
    }
}

struct MobileDuoAutoSplitState {
    private(set) var closedObserved = false
    private(set) var pendingOpen = false

    mutating func observe(_ posture: MobileDuoPosture, enabled: Bool) {
        switch posture {
        case .closed:
            closedObserved = true
            pendingOpen = false
        case .transitional:
            if closedObserved && enabled { pendingOpen = true }
        case .open:
            pendingOpen = pendingOpen || (closedObserved && enabled)
            closedObserved = false
        }
    }

    mutating func consumeIfReady(enabled: Bool, expanded: Bool, planAvailable: Bool) -> Bool {
        guard pendingOpen else { return false }
        if !enabled || !planAvailable { pendingOpen = false; return false }
        guard expanded else { return false }
        pendingOpen = false
        closedObserved = false
        return true
    }

    mutating func cancel() { pendingOpen = false }
    mutating func rearmDuringTransition(enabled: Bool) {
        if enabled { pendingOpen = true }
    }
}

struct MobileDuoPanePlan: Equatable {
    let first: MobileDestination
    let second: MobileDestination

    static func resolve(current: MobileDestination, preferred: MobileDestination,
                        secondView: MobileDuoSecondView, available: Set<MobileDestination>) -> Self? {
        guard available.contains(.home) else { return nil }
        let active = available.contains(current) ? current : .home
        let companion = preferred != .terminal && available.contains(preferred) ? preferred : .home
        switch secondView {
        case .terminal:
            guard available.contains(.terminal) else { return nil }
            return Self(first: active == .terminal ? companion : active, second: .terminal)
        case .currentlyOpenView:
            if companion != active { return Self(first: companion, second: active) }
            let alternate = MobileDestination.allCases.first { $0 != active && $0 != .terminal && available.contains($0) }
            guard let alternate else { return nil }
            return Self(first: alternate, second: active)
        }
    }
}

struct MobileDuoHingeObserver: ViewModifier {
    let action: (MobileDuoPosture, CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                guard let status = context.hinge?.status else { return }
                let angle = CGFloat(context.hinge?.angle.degrees ?? 0)
                if angle <= 5 { action(.closed, angle) }
                else if status == .fullyOpen { action(.open, angle) }
                else { action(.transitional, angle) }
            }
        } else { content }
    }
}

struct MobileSplitSizing {
    static func bounds(length: CGFloat, minimumWidth: CGFloat = 100) -> ClosedRange<CGFloat> {
        let minimum = min(180, max(minimumWidth, length * 0.3))
        let lower = min(0.5, minimum / max(length, 1))
        return lower...(1 - lower)
    }
    static func ratio(position: CGFloat, length: CGFloat, minimumWidth: CGFloat = 100) -> CGFloat {
        let bounds = bounds(length: length, minimumWidth: minimumWidth)
        let value = min(bounds.upperBound, max(bounds.lowerBound, position / max(length, 1)))
        return abs(value - 0.5) <= 0.025 ? 0.5 : value
    }
}

struct MobileSplitWorkspace<First: View, Second: View>: View {
    @Environment(MobileData.self) private var data
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Binding var first: MobileDestination
    @Binding var second: MobileDestination
    @Binding var fraction: CGFloat
    let destinations: [MobileDestination]
    @ViewBuilder var firstContent: First
    @ViewBuilder var secondContent: Second
    let revealProgress: CGFloat
    let revealsFirst: Bool
    let duoAutoUnfolding: Bool
    let compactSelectors: Bool
    let closedWorkspaceSize: CGSize
    let leadingRailWidth: CGFloat
    let excludedLeadingHeight: CGFloat
    let onManualResize: () -> Void
    @State private var origin: CGFloat?
    @State private var centered = true
    @State private var automaticOrientation: MobileSplitOrientation?
    init(first: Binding<MobileDestination>, second: Binding<MobileDestination>,
         fraction: Binding<CGFloat>, destinations: [MobileDestination],
         revealProgress: CGFloat = 1, revealsFirst: Bool = true,
         duoAutoUnfolding: Bool = false, compactSelectors: Bool = false,
         closedWorkspaceSize: CGSize = .zero,
         leadingRailWidth: CGFloat = 0,
         excludedLeadingHeight: CGFloat = 0,
         onManualResize: @escaping () -> Void = {},
         @ViewBuilder firstContent: () -> First, @ViewBuilder secondContent: () -> Second) {
        _first = first
        _second = second
        _fraction = fraction
        self.destinations = destinations
        self.firstContent = firstContent()
        self.secondContent = secondContent()
        self.revealProgress = revealProgress
        self.revealsFirst = revealsFirst
        self.duoAutoUnfolding = duoAutoUnfolding
        self.compactSelectors = compactSelectors
        self.closedWorkspaceSize = closedWorkspaceSize
        self.leadingRailWidth = leadingRailWidth
        self.excludedLeadingHeight = excludedLeadingHeight
        self.onManualResize = onManualResize
    }
    var body: some View {
        GeometryReader { geometry in
            let preference = data.preferences.splitOrientation
            let compactPhone = UIDevice.current.userInterfaceIdiom == .phone && horizontalSizeClass == .compact
            let phoneLandscape = verticalSizeClass == .compact
            let previousOrientation = automaticOrientation
            let orientation: MobileSplitOrientation = preference.resolved(size: geometry.size,
                compactPhone: compactPhone && !duoAutoUnfolding,
                phoneLandscape: phoneLandscape, previous: previousOrientation)
            let stacked = orientation == .horizontal
            let length = max(1, (stacked ? geometry.size.height : geometry.size.width) - 16)
            let minimumWidth: CGFloat = UIDevice.current.userInterfaceIdiom == .phone && !stacked ? 160 : 100
            let limits = MobileSplitSizing.bounds(length: length, minimumWidth: minimumWidth)
            let visibleAreaCorrection: CGFloat = stacked ? -excludedLeadingHeight / (2 * length) : 0
            let dividerLength = 16 * revealProgress
            let totalLength = length + 16
            let railWidth = stacked ? 0 : leadingRailWidth
            // Measure the requested split from the full workspace, so a Slim
            // navigation rail takes space only from the left pane.
            let requestedFirstLength = fraction * (totalLength + railWidth) - railWidth - dividerLength / 2
            let ratio = min(limits.upperBound, max(limits.lowerBound,
                requestedFirstLength / length + visibleAreaCorrection))
            let targetCompanionLength = length * (revealsFirst ? ratio : 1 - ratio)
            let heldCurrentLength = stacked ? closedWorkspaceSize.height : closedWorkspaceSize.width
            let availableLength = totalLength - dividerLength
            let targetCurrentLength = length - targetCompanionLength
            let currentLength: CGFloat = {
                guard duoAutoUnfolding && revealsFirst && heldCurrentLength > 0 else {
                    return availableLength - targetCompanionLength * revealProgress
                }
                if stacked {
                    // The tall cover screen and open workspace have different heights.
                    // Interpolate to the selected ratio measured below the app header.
                    return min(availableLength, max(0, heldCurrentLength +
                        (targetCurrentLength - heldCurrentLength) * revealProgress))
                }
                return MobileDuoMorphProgress.expandingCurrentLength(
                    heldLength: heldCurrentLength,
                    targetLength: targetCurrentLength,
                    availableLength: availableLength,
                    revealProgress: revealProgress)
            }()
            let companionLength = availableLength - currentLength
            let firstLength = revealsFirst ? companionLength : currentLength
            let secondLength = revealsFirst ? currentLength : companionLength
            let revealOpacity = duoAutoUnfolding && revealsFirst ? revealProgress : 1
            let companionOpacity = min(1, max(0, (companionLength - 70) / 60)) * revealOpacity
            let dividerOpacity = min(1, max(0, (companionLength - 80) / 60)) * revealOpacity
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            let selectorHeight: CGFloat = compactSelectors ? 24 : (UIDevice.current.userInterfaceIdiom == .phone ? 44 : 48)
            layout {
                VStack(spacing: 0) {
                    selector("View 1", selection: $first).padding(.vertical, 2).background(Color("ThemeHeader"))
                        .frame(height: selectorHeight * revealProgress).layoutPriority(1).clipped().zIndex(1)
                        .opacity(reduceMotion ? (revealProgress >= 0.99 ? 1 : 0) : revealProgress)
                    Group {
                        if revealProgress > 0 || !revealsFirst { firstContent }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(revealsFirst ? (reduceMotion ? (companionLength >= 100 ? 1 : 0) : companionOpacity) : 1)
                }.frame(width: stacked ? nil : firstLength, height: stacked ? firstLength : nil).clipped()
                divider(length: length, stacked: stacked, minimumWidth: minimumWidth,
                        firstLength: firstLength, railWidth: railWidth,
                        totalLength: totalLength, dividerLength: dividerLength,
                        visibleAreaCorrection: visibleAreaCorrection)
                    .frame(width: stacked ? nil : dividerLength, height: stacked ? dividerLength : nil)
                    .opacity(reduceMotion ? (companionLength >= 100 ? 1 : 0) : dividerOpacity)
                    .allowsHitTesting(revealProgress >= 0.99)
                VStack(spacing: 0) {
                    selector("View 2", selection: $second).padding(.vertical, 2).background(Color("ThemeHeader"))
                        .frame(height: selectorHeight * revealProgress).clipped()
                        .opacity(reduceMotion ? (revealProgress >= 0.99 ? 1 : 0) : revealProgress)
                    Group {
                        if revealProgress > 0 || revealsFirst { secondContent }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(revealsFirst ? 1 : (reduceMotion ? (companionLength >= 100 ? 1 : 0) : companionOpacity))
                }.frame(width: stacked ? nil : secondLength, height: stacked ? secondLength : nil).clipped()
            }.coordinateSpace(name: "split.workspace")
                .onChange(of: fraction) { _, value in centered = value == 0.5 }
                .onGeometryChange(for: MobileSplitOrientation.self) { proxy in
                    preference.resolved(size: proxy.size, compactPhone: compactPhone,
                        phoneLandscape: phoneLandscape, previous: previousOrientation)
                } action: { value in
                    if data.preferences.splitOrientation == .auto && !duoAutoUnfolding { automaticOrientation = value }
                    origin = nil
                }
        }
    }
    private func selector(_ title: String, selection: Binding<MobileDestination>) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { Text(title).fixedSize(); destinationPicker(title, selection: selection) }
            VStack(alignment: .leading, spacing: 0) { Text(title); destinationPicker(title, selection: selection) }
        }
        .font(.caption)
        .foregroundStyle(Color("ThemeSecondary"))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }
    private func destinationPicker(_ title: String, selection: Binding<MobileDestination>) -> some View {
        Menu {
            ForEach(destinations) { route in
                Button {
                    selection.wrappedValue = route
                } label: {
                    if data.readOnly && route.requiresUnlockedWorkspace {
                        Label(route.rawValue, systemImage: "lock.fill")
                    } else { Text(route.rawValue) }
                }.disabled(!data.canNavigate(route))
                    .accessibilityIdentifier("workspace.option." + route.rawValue)
            }
        } label: {
            HStack(spacing: 4) {
                Text(selection.wrappedValue.rawValue).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }.foregroundStyle(Color("ThemeGreen"))
                .frame(minHeight: compactSelectors ? 22 : 44)
                .contentShape(Rectangle())
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("workspace." + title)
    }
    private func divider(length: CGFloat, stacked: Bool, minimumWidth: CGFloat,
                         firstLength: CGFloat, railWidth: CGFloat, totalLength: CGFloat,
                         dividerLength: CGFloat, visibleAreaCorrection: CGFloat) -> some View {
        Rectangle().fill(Color.clear)
            .overlay { Capsule().fill(Color(centered ? "ThemeOrange" : "ThemeBorder")).frame(width: stacked ? 36 : 2, height: stacked ? 2 : 36) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("split.workspace")).onChanged { value in
                onManualResize()
                if origin == nil { origin = firstLength }
                let displayed = MobileSplitSizing.ratio(position: (origin ?? length / 2) +
                    (stacked ? value.translation.height : value.translation.width),
                    length: length, minimumWidth: minimumWidth)
                let next = (railWidth + (displayed - visibleAreaCorrection) * length +
                    dividerLength / 2) / (railWidth + totalLength)
                if next == 0.5 && !centered { UISelectionFeedbackGenerator().selectionChanged() }
                centered = next == 0.5
                fraction = next
            }.onEnded { _ in origin = nil })
            .accessibilityElement().accessibilityLabel("Resize Split-View")
            .accessibilityIdentifier("workspace.divider")
            .accessibilityHint(stacked ? "Top & Bottom" : "Side by Side")
            .accessibilityValue("\(Int((fraction * 100).rounded())) percent View 1")
            .accessibilityAdjustableAction { direction in
                onManualResize()
                let delta: CGFloat = direction == .increment ? 0.05 : -0.05
                fraction = MobileSplitSizing.ratio(position: (fraction + delta) * length, length: length, minimumWidth: minimumWidth)
                centered = fraction == 0.5
            }
    }
}
