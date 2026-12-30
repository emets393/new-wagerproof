import SwiftUI
import UIKit

/// The small thinking bubble over the Agents tab while one of the user's agents
/// is working.
///
/// The system tab bar gives no anchor for a tab item, and on iOS 26 it moves
/// when it minimises. So this reads where the "Agents" title is on screen and
/// hides whenever it cannot find it.
struct AgentThinkingBubble: View {
    let isActive: Bool
    @State private var anchor: CGPoint?

    var body: some View {
        GeometryReader { proxy in
            if isActive {
                let frame = proxy.frame(in: .global)
                ZStack {
                    if let anchor {
                        AgentThinkingDots()
                            .position(x: anchor.x - frame.minX + 12, y: anchor.y - frame.minY + 6)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: anchor == nil)
                .task {
                    while !Task.isCancelled {
                        let next = Self.tabAnchor(title: "Agents")
                        if next != anchor { anchor = next }
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
                .onDisappear { anchor = nil }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(!isActive || anchor == nil)
    }

    /// Top centre of the tab's item, in window coordinates.
    private static func tabAnchor(title: String) -> CGPoint? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow), window.rootViewController?.presentedViewController == nil,
              let bar = firstView(in: window, where: { $0 is UITabBar && isShown($0) }),
              let label = firstView(in: bar, where: { ($0 as? UILabel)?.text == title && isShown($0) }) else { return nil }
        // The label sits under the icon; step up to the control that holds both.
        var item: UIView = label
        while let parent = item.superview, parent !== bar, parent.bounds.width < bar.bounds.width / 2, parent.bounds.height <= bar.bounds.height {
            item = parent
        }
        let frame = item.convert(item.bounds, to: nil)
        guard window.bounds.intersects(frame) else { return nil }
        return CGPoint(x: frame.midX, y: frame.minY)
    }

    private static func isShown(_ view: UIView) -> Bool {
        var current: UIView? = view
        while let candidate = current {
            if candidate.isHidden || candidate.alpha < 0.05 { return false }
            current = candidate.superview
        }
        return true
    }

    private static func firstView(in root: UIView, where matches: (UIView) -> Bool) -> UIView? {
        if matches(root) { return root }
        for child in root.subviews {
            if let found = firstView(in: child, where: matches) { return found }
        }
        return nil
    }
}

struct AgentThinkingDots: View {
    var individual = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    let lift = reduceMotion ? 0 : lift(context.date, index)
                    Circle()
                        .fill(Color.primary)
                        .frame(width: 4, height: 4)
                        .opacity(reduceMotion ? 1 : 0.45 + 0.55 * lift)
                        .offset(y: 1 - 3 * lift)
                }
            }
        }
        .frame(width: 33, height: 21)
        .background {
            if #available(iOS 26.0, *) {
                Color.clear.glassEffect(.regular, in: Capsule())
            } else {
                Capsule().fill(.regularMaterial)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(individual ? "Checking games" : "Agents are checking games")
        .accessibilityIdentifier(individual ? "agent.thinking" : "agents.thinking")
    }

    /// 0...1, each dot 0.16 s behind the one before it.
    private func lift(_ date: Date, _ index: Int) -> Double {
        let phase = ((date.timeIntervalSinceReferenceDate - Double(index) * 0.16) / 1.1).truncatingRemainder(dividingBy: 1)
        return phase < 0.6 ? sin(phase / 0.6 * .pi) : 0
    }
}
