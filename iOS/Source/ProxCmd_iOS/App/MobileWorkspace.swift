import SwiftUI
import UIKit

enum MobileMenuMode: String, CaseIterable {
    case full, slim, hidden
}

struct MobileMenuAutoHide {
    static let interval: TimeInterval = 5
    private(set) var deadline: TimeInterval?

    mutating func noteActivity(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        deadline = time + Self.interval
    }

    mutating func clear() {
        deadline = nil
    }

    func shouldRetract(at time: TimeInterval = ProcessInfo.processInfo.systemUptime, enabled: Bool, interacting: Bool) -> Bool {
        guard let deadline else { return false }
        return enabled && !interacting && time >= deadline
    }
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

enum MobilePane: Hashable {
    case primary, secondary
}

struct MobileInputFocus: Hashable {
    let pane: MobilePane
    let field: Namespace.ID
}

private struct MobileInputModifier: ViewModifier {
    @Environment(\.mobilePane) private var pane
    @Environment(\.mobileInputFocus) private var focus
    @Namespace private var field

    func body(content: Content) -> some View {
        if let focus {
            content.focused(focus, equals: MobileInputFocus(pane: pane, field: field))
        } else {
            content
        }
    }
}

extension View {
    func mobileInput() -> some View { modifier(MobileInputModifier()) }
}

extension EnvironmentValues {
    @Entry var mobilePane: MobilePane = .primary
    @Entry var mobileInputFocus: FocusState<MobileInputFocus?>.Binding?
    @Entry var expandedPhone = false
    @Entry var mobileOcclusion: CGRect = .null
}

extension GeometryProxy {
    func localRegion(_ rect: CGRect) -> CGRect {
        let frame = frame(in: .named("mobile.window"))
        return rect.intersection(frame).offsetBy(dx: -frame.minX, dy: -frame.minY)
    }

    var statusRegion: CGRect {
        guard #available(iOS 27.1, *) else { return .null }
        return reservedRegions(kind: .occlusion).filter(\.isActive).reduce(CGRect.null) { $0.union($1.frame) }
    }
}

struct MobileDuoDisplayGeometry {
    let size: CGSize
    let safe: EdgeInsets
    let region: CGRect
    let isPhone: Bool

    init(size: CGSize, safe: EdgeInsets, region: CGRect, isPhone: Bool) {
        self.size = size
        self.safe = safe
        self.isPhone = isPhone
        let atCorner = (region.minX <= 1 || region.maxX >= size.width - 1)
            && (region.minY <= 1 || region.maxY >= size.height - 1)
        self.region = isPhone && atCorner && region.width < size.width / 2 && region.height < size.height / 2 ? region : .null
    }

    var expandedPhone: Bool { isPhone && min(size.width, size.height) >= 600 }
    var hasDuoHeader: Bool { !region.isNull }
    var workspaceWidth: CGFloat { size.width - margins.leading - margins.trailing }
    var margins: EdgeInsets {
        EdgeInsets(top: hasDuoHeader ? 0 : safe.top,
                   leading: hasDuoHeader ? 0 : safe.leading, bottom: safe.bottom,
                   trailing: hasDuoHeader ? 0 : safe.trailing)
    }
    var headerHeight: CGFloat { hasDuoHeader ? 48 : 52 }
    var headerLeadingPadding: CGFloat {
        let inset: CGFloat = expandedPhone ? (size.width > size.height ? 68 : 58) : (hasDuoHeader ? 26 : 16)
        return max(inset, region.minX < size.width / 2 && region.minY < headerHeight ? region.maxX + 8 : 0)
    }
    var headerTrailingPadding: CGFloat {
        region.minX > size.width / 2 && region.minY < headerHeight ? size.width - region.minX + 8 : (expandedPhone ? 28 : 14)
    }
    var headerSpace: CGFloat { workspaceWidth - headerLeadingPadding - headerTrailingPadding }
    var headerTitleSize: CGFloat { headerSpace < 390 ? 22 : 25 }
    var headerIconSize: CGFloat { headerSpace < 390 ? 21 : 23 }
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
        let minimum = max(minimumWidth, min(180, length * 0.3))
        let lower = min(0.5, minimum / max(length, 1))
        return lower...(1 - lower)
    }
    static func stackedShare(_ share: CGFloat, length: CGFloat, first: MobileDestination,
                             second: MobileDestination) -> CGFloat {
        guard length < 208, (first == .terminal) != (second == .terminal) else { return share }
        let terminal = min(104, max(length / 2, length - 56)) / max(1, length)
        return first == .terminal ? max(share, terminal) : min(share, 1 - terminal)
    }
    static func ratio(position: CGFloat, length: CGFloat, minimumWidth: CGFloat = 100) -> CGFloat {
        let bounds = bounds(length: length, minimumWidth: minimumWidth)
        let value = min(bounds.upperBound, max(bounds.lowerBound, position / max(length, 1)))
        return abs(value - 0.5) <= 0.025 ? 0.5 : value
    }
}

struct MobileSplitWorkspace<First: View, Second: View>: View {
    @Environment(MobileData.self) private var data
    @Environment(\.mobileOcclusion) private var occlusion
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
    let keyboardOverlap: CGFloat
    let editingFirst: Bool?
    let sidebarWidth: CGFloat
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
         keyboardOverlap: CGFloat,
         editingFirst: Bool?,
         sidebarWidth: CGFloat,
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
        self.keyboardOverlap = keyboardOverlap
        self.editingFirst = editingFirst
        self.sidebarWidth = sidebarWidth
        self.onManualResize = onManualResize
    }
    var body: some View {
        GeometryReader { geometry in
            let preference = data.preferences.splitOrientation
            let compactPhone = UIDevice.current.userInterfaceIdiom == .phone && horizontalSizeClass == .compact
            let phoneLandscape = verticalSizeClass == .compact
            let normal = CGSize(width: max(0, geometry.size.width - sidebarWidth), height: geometry.size.height + keyboardOverlap)
            let orientation = preference.resolved(size: normal, compactPhone: compactPhone && !duoAutoUnfolding,
                phoneLandscape: phoneLandscape, previous: automaticOrientation)
            let stacked = orientation == .horizontal
            let bounds = editingFirst == nil ? geometry.size : normal
            let length = max(1, (stacked ? bounds.height : bounds.width) - 16)
            let terminal = first == .terminal || second == .terminal
            let minimumWidth: CGFloat = stacked ? (terminal ? 174 : 100) : (terminal ? 190 : 160)
            let limits = MobileSplitSizing.bounds(length: length, minimumWidth: minimumWidth)
            let visibleAreaCorrection: CGFloat = stacked ? -excludedLeadingHeight / (2 * length) : 0
            let dividerLength = 16 * revealProgress
            let totalLength = length + 16
            let railWidth = stacked ? 0 : leadingRailWidth
            // Measure the requested split from the full workspace, so a Slim
            // navigation rail takes space only from the left pane.
            let requestedFirstLength = fraction * (totalLength + railWidth) - railWidth - dividerLength / 2
            let clamped = min(limits.upperBound, max(limits.lowerBound,
                requestedFirstLength / length + visibleAreaCorrection))
            let ratio = stacked ? MobileSplitSizing.stackedShare(clamped, length: length, first: first, second: second) : clamped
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
            let opacity = reduceMotion ? (revealProgress >= 0.99 ? 1.0 : 0.0) : revealProgress
            let selectorHeight: CGFloat = stacked && length < 300 ? 26 : (compactSelectors ? 36 : 44)
            let firstSize = stacked ? CGSize(width: bounds.width, height: firstLength) : CGSize(width: firstLength, height: bounds.height)
            let secondSize = stacked ? CGSize(width: bounds.width, height: secondLength) : CGSize(width: secondLength, height: bounds.height)
            ZStack(alignment: .topLeading) {
                workspacePane(firstPane: true, selection: $first, height: selectorHeight, opacity: opacity,
                              active: editingFirst, size: editingFirst == true ? geometry.size : firstSize) {
                    if revealProgress > 0 || !revealsFirst { firstContent }
                }
                divider(length: length, stacked: stacked, minimumWidth: minimumWidth,
                        firstLength: firstLength, railWidth: railWidth,
                        totalLength: totalLength, dividerLength: dividerLength,
                        visibleAreaCorrection: visibleAreaCorrection)
                    .frame(width: stacked ? bounds.width : dividerLength, height: stacked ? dividerLength : bounds.height)
                    .offset(x: stacked ? 0 : firstLength, y: stacked ? firstLength : 0)
                    .opacity(editingFirst == nil ? opacity : 0)
                    .accessibilityHidden(editingFirst != nil)
                    .allowsHitTesting(editingFirst == nil && revealProgress >= 0.99)
                workspacePane(firstPane: false, selection: $second, height: selectorHeight, opacity: opacity,
                              active: editingFirst.map { !$0 }, size: editingFirst == false ? geometry.size : secondSize) {
                    if revealProgress > 0 || revealsFirst { secondContent }
                }
                .offset(x: stacked || editingFirst == false ? 0 : firstLength + dividerLength,
                        y: !stacked || editingFirst == false ? 0 : firstLength + dividerLength)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
            .coordinateSpace(name: "split.workspace")
            .onChange(of: fraction) { _, value in centered = value == 0.5 }
            .onChange(of: orientation, initial: true) {
                if preference == .auto && !duoAutoUnfolding { automaticOrientation = orientation }
                origin = nil
            }
        }
    }

    private func workspacePane<Content: View>(firstPane: Bool, selection: Binding<MobileDestination>,
                                              height: CGFloat, opacity: Double, active: Bool?, size: CGSize,
                                              @ViewBuilder content: () -> Content) -> some View {
        let title = firstPane ? "View 1" : "View 2"
        return VStack(spacing: 0) {
            GeometryReader { proxy in
                let region = proxy.localRegion(occlusion)
                let compact = proxy.size.width - region.width < 145
                HStack(spacing: 6) {
                    if !compact { Text(title).fixedSize() }
                    destinationPicker(title, selection: selection, compact: compact)
                }
                .font(.caption).dynamicTypeSize(...DynamicTypeSize.xLarge).foregroundStyle(Color("ThemeSecondary"))
                .padding(.leading, region.minX < 1 ? region.width : 0)
                .padding(.trailing, region.maxX >= proxy.size.width ? region.width : 0)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(height: active == true ? 0 : height * revealProgress)
            .background(Color("ThemeHeader")).clipped()
            .opacity(active == true ? 0 : opacity)
            .accessibilityHidden(active == true)
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(firstPane == revealsFirst ? opacity : 1)
        }
        .frame(width: max(0, size.width), height: max(0, size.height), alignment: .topLeading)
        .clipped()
        .opacity(active == false ? 0 : 1)
        .allowsHitTesting(active != false)
        .accessibilityHidden(active == false)
    }

    private func destinationPicker(_ title: String, selection: Binding<MobileDestination>, compact: Bool) -> some View {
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
                Text(compact ? title : selection.wrappedValue.rawValue).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }.foregroundStyle(Color("ThemeGreen"))
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title + ", " + selection.wrappedValue.rawValue)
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
