import SwiftUI
import WagerproofDesign
import WagerproofModels

/// "How Agent Swarm works": the explanation, then an illustration of the
/// shared research feeding one agent's review.
///
/// The counts and times are live. The review in the illustration is an example
/// on a loop, labeled as one. Nothing here can start a run.
struct AgentSwarmExplainer<Details: View>: View {
    let agentName: String
    let spriteIndex: Int
    let accent: Color
    let report: AgentSwarmReport?
    let onClose: () -> Void
    /// Called after a section opens at the end of the page.
    let onReveal: () -> Void
    /// The report behind the counts, shown under them on request.
    @ViewBuilder let details: Details

    @State private var playback = Playback()
    @State private var isVisible = false
    @State private var isInView = true
    @State private var showsDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene

    private static var margin: CGFloat { 22 }
    private var isRunning: Bool { !reduceMotion && isVisible && isInView && scene == .active }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, Self.margin)
            VStack(spacing: 0) {
                diagram
                    .onScrollVisibilityChange(threshold: 0.05) { isInView = $0 }
                coverage
            }
            .frame(maxWidth: .infinity)
            .background { SwarmBand() }
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .onChange(of: isRunning, initial: true) { _, running in playback.run(running) }
    }

    // MARK: - Explanation

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text("How Agent Swarm works").font(.title2.weight(.bold)).tracking(-0.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 9).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Color(hex: 0xD6DADC))
                        .frame(width: 32, height: 32)
                        .background(.white.opacity(0.07), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.05)) }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(SwarmPress())
                .padding(.trailing, -8)
                .accessibilityLabel("Close")
            }
            .padding(.top, 18).padding(.bottom, 13)
            intro("Agent Swarm is always on.",
                  "Even while you’re away, WagerProof’s models regularly check game lines and player props to build a shortlist for \(agentName).") {
                SwarmGlyph()
            }
            .padding(.bottom, 13)
            intro("\(agentName) applies your strategy.",
                  "\(agentName) can search the full board, test picks against past results and check live odds and injury news. Only picks that fit your strategy make the cut.") {
                SwarmFace(shape: spriteIndex, tint: accent, yaw: -16, pitch: -14)
            }
        }
        .padding(.bottom, 17)
    }

    private func intro(_ title: String, _ detail: String, @ViewBuilder icon: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 11) {
            icon().frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(.white)
                Text(detail).font(.subheadline).foregroundStyle(Color(hex: 0xC5CDD5)).lineSpacing(2.5)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Illustration

    private var diagram: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / SwarmScene.size.width
            ZStack {
                Canvas { context, _ in
                    context.scaleBy(x: scale, y: scale)
                    SwarmScene.backdrop(context)
                }
                TimelineView(.animation(minimumInterval: 1 / 60, paused: !isRunning)) { tick in
                    let demo = playback.demo(at: tick.date)
                    let scene = SwarmScene(demo: demo, still: reduceMotion)
                    ZStack {
                        Canvas { context, _ in
                            context.scaleBy(x: scale, y: scale)
                            scene.network(context)
                        }
                        SwarmFace(shape: spriteIndex, tint: accent, yaw: scene.gaze.yaw, pitch: scene.gaze.pitch, blink: scene.blink)
                            .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.28), value: demo.step)
                            .frame(width: 66 * scale, height: 66 * scale)
                            .offset(y: scene.bob * scale)
                            .position(x: 210 * scale, y: 165 * scale)
                        Canvas { context, _ in
                            context.scaleBy(x: scale, y: scale)
                            scene.delivery(context)
                        }
                        SwarmNodes(scale: scale, step: demo.step, isAnswering: !reduceMotion && demo.isAnswering,
                                   delivered: demo.delivered, agentName: agentName, shortlisted: report?.shortlisted,
                                   hasReport: report != nil, still: reduceMotion, onSelect: select)
                            .equatable()
                    }
                }
            }
        }
        .aspectRatio(SwarmScene.size, contentMode: .fit)
        // An iPad sheet is much wider than the drawing needs.
        .frame(maxWidth: 480)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Example illustration. Agent Swarm keeps screening the pick universe and refreshing the shortlist while \(agentName) reviews. \(agentName) can use the full board and the shortlist, check history, live odds and injury news, apply your strategy and share picks.")
    }

    /// The live numbers. They open the report they come from.
    private var coverage: some View {
        VStack(alignment: .leading, spacing: 0) {
            let line = report?.coverage() ?? (report == nil ? "Live counts are still loading" : "Live counts aren’t available right now")
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) {
                    showsDetails.toggle()
                    if showsDetails { onReveal() }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(line).font(.caption2.monospacedDigit()).tracking(0.1).multilineTextAlignment(.center)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(showsDetails ? 180 : 0)).accessibilityHidden(true)
                }
                .foregroundStyle(Color(hex: 0xA3AFBB))
                .frame(maxWidth: .infinity, minHeight: 32)
                .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(SwarmPress())
            .accessibilityLabel("Live research. \(line)")
            .accessibilityValue(showsDetails ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows the counts and when each source was updated")
            if showsDetails {
                details.padding(.top, 4).padding(.bottom, 12).transition(.opacity)
            }
        }
        .padding(.horizontal, Self.margin).padding(.bottom, 4)
    }

    private func select(_ node: SwarmNode) {
        playback.edit { demo in
            // With motion disabled each tap shows one more ticket, then resets.
            if reduceMotion && node == .picks && demo.step == .picks {
                demo.stepForward()
            } else {
                demo.select(node.step, playing: !reduceMotion)
            }
        }
    }
}

/// Where the example is, and since when it has been moving. Every frame is
/// worked out from these two values, so a hidden page costs nothing.
private struct Playback {
    private var base = AgentSwarmDemo()
    private var since: Date?

    func demo(at date: Date) -> AgentSwarmDemo {
        since.map { base.advanced(by: date.timeIntervalSince($0)) } ?? base
    }

    mutating func run(_ running: Bool) {
        guard running != (since != nil) else { return }
        base = demo(at: .now)
        since = running ? .now : nil
    }

    mutating func edit(_ change: (inout AgentSwarmDemo) -> Void) {
        base = demo(at: .now)
        change(&base)
        if since != nil { since = .now }
    }
}

// MARK: - Nodes

private enum SwarmNode: CaseIterable {
    case universe, swarm, shortlist, strategy, agent, picks, history, odds, news

    /// The step a tap opens.
    var step: AgentSwarmDemo.Step {
        switch self {
        case .universe: .fullBoard
        case .swarm: .scanning
        case .shortlist: .shortlist
        case .strategy: .strategy
        case .agent: .firstLook
        case .picks: .picks
        case .history: .history
        case .odds: .odds
        case .news: .news
        }
    }

    /// The node a step is about.
    static func active(_ step: AgentSwarmDemo.Step) -> SwarmNode {
        switch step {
        case .scanning: .swarm
        case .shortlist, .firstLook: .shortlist
        case .fullBoard: .universe
        case .strategy: .strategy
        case .history: .history
        case .odds: .odds
        case .news: .news
        case .picks: .picks
        }
    }

    var center: CGPoint {
        switch self {
        case .universe: CGPoint(x: 66, y: 63)
        case .swarm: CGPoint(x: 210, y: 63)
        case .shortlist: CGPoint(x: 354, y: 63)
        case .strategy: CGPoint(x: 66, y: 165)
        case .agent: CGPoint(x: 210, y: 165)
        case .picks: CGPoint(x: 354, y: 165)
        case .history: CGPoint(x: 66, y: 265)
        case .odds: CGPoint(x: 210, y: 265)
        case .news: CGPoint(x: 354, y: 265)
        }
    }

    /// Vertical reach of the tap area around the center.
    var reach: ClosedRange<CGFloat> {
        switch self {
        case .universe, .swarm, .shortlist: -54...36
        default: -34...54
        }
    }

    var symbol: String? {
        switch self {
        case .strategy: "slider.horizontal.3"
        case .history: "clock.arrow.circlepath"
        case .odds: "chart.line.uptrend.xyaxis"
        case .news: "newspaper"
        case .universe, .swarm, .shortlist, .agent, .picks: nil
        }
    }
}

/// Names, source icons and tap areas. It redraws when a step or a count
/// changes, not on every frame.
private struct SwarmNodes: View, Equatable {
    let scale: CGFloat
    let step: AgentSwarmDemo.Step
    let isAnswering: Bool
    let delivered: Int
    let agentName: String
    let shortlisted: Int?
    let hasReport: Bool
    let still: Bool
    let onSelect: (SwarmNode) -> Void

    @ScaledMetric(relativeTo: .footnote) private var scaledLabel = 13.3

    // The columns are 144 apart, which bounds how far the names can grow.
    private var labelSize: CGFloat { min(max(scaledLabel, 12), 16.5) * scale }

    static func == (a: Self, b: Self) -> Bool {
        a.scale == b.scale && a.step == b.step && a.isAnswering == b.isAnswering && a.delivered == b.delivered
            && a.agentName == b.agentName && a.shortlisted == b.shortlisted && a.hasReport == b.hasReport && a.still == b.still
    }

    var body: some View {
        ZStack {
            ForEach(SwarmNode.allCases, id: \.self) { node in
                let middle = (node.reach.lowerBound + node.reach.upperBound) / 2
                Button { onSelect(node) } label: {
                    ZStack { content(node, middle: middle) }
                        .frame(width: 116 * scale, height: (node.reach.upperBound - node.reach.lowerBound) * scale)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SwarmPress())
                .accessibilityLabel(label(node))
                .accessibilityHint(node == .picks ? (still ? "Steps through the example picks" : "Replays the example picks") : "Shows this part of the example")
                .accessibilityAddTraits(SwarmNode.active(step) == node ? .isSelected : [])
                .position(x: node.center.x * scale, y: (node.center.y + middle) * scale)
            }
        }
    }

    @ViewBuilder private func content(_ node: SwarmNode, middle: CGFloat) -> some View {
        let isActive = SwarmNode.active(step) == node
        switch node {
        case .universe: name("Pick universe", y: -42.5 - middle)
        case .swarm:
            name("Agent Swarm", y: -42.5 - middle)
            Text("Always on").font(.system(size: labelSize * 0.86, weight: .semibold)).foregroundStyle(SwarmScene.mint)
                .fixedSize()
                .frame(width: 80 * scale, alignment: .leading)
                .offset(x: 15 * scale, y: (38.3 - middle) * scale)
        case .shortlist:
            name("Shortlist", y: -42.5 - middle)
            Text(shortlisted?.formatted() ?? "—").font(.system(size: 21 * scale, weight: .bold).monospacedDigit())
                .foregroundStyle(SwarmScene.mint).lineLimit(1).minimumScaleFactor(0.45)
                .frame(width: 39 * scale)
                .offset(x: 7 * scale, y: (3 - middle) * scale)
        case .agent:
            // The pill keeps the link below from running through the name.
            Text(agentName).font(.system(size: labelSize, weight: .semibold)).foregroundStyle(Color(hex: 0xF5F7FA))
                .lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 8 * scale).padding(.vertical, 1.5 * scale)
                .background(Color(hex: 0x141E29), in: Capsule())
                .frame(maxWidth: 112 * scale)
                .offset(y: (44 - middle) * scale)
        case .picks:
            Text(delivered == 1 ? "1 example pick" : "\(delivered) example picks")
                .font(.system(size: labelSize, weight: .medium).monospacedDigit())
                .foregroundStyle(delivered > 0 ? SwarmScene.mint : isActive ? .white : Color(hex: 0xC3CCD8))
                .contentTransition(still ? .identity : .numericText(value: Double(delivered)))
                .animation(still ? nil : .snappy(duration: 0.2), value: delivered)
                .lineLimit(1).minimumScaleFactor(0.8)
                .offset(y: (36.5 - middle) * scale)
        case .strategy: source(node, "Your strategy", isActive, middle)
        case .history: source(node, "History", isActive, middle)
        case .odds: source(node, "Live odds", isActive, middle)
        case .news: source(node, "Injury news", isActive, middle)
        }
    }

    private func name(_ text: String, y: CGFloat) -> some View {
        Text(text).font(.system(size: labelSize, weight: .semibold)).foregroundStyle(Color(hex: 0xF5F7FA))
            .fixedSize().offset(y: y * scale)
    }

    @ViewBuilder private func source(_ node: SwarmNode, _ title: String, _ isActive: Bool, _ middle: CGFloat) -> some View {
        let answers = isActive && isAnswering
        let ink = Color(hex: answers ? 0x63EFB0 : isActive ? 0x8DC6FF : 0xABC5E5)
        ZStack {
            Circle().fill(Color(hex: answers ? 0x133A30 : isActive ? 0x223D53 : 0x202B37))
            Circle().strokeBorder(isActive ? ink : Color(hex: 0x3A4756), lineWidth: 1.1 * scale)
            Image(systemName: node.symbol ?? "circle").font(.system(size: 16.5 * scale, weight: .medium)).foregroundStyle(ink)
        }
        .frame(width: 40 * scale, height: 40 * scale)
        .offset(y: -middle * scale)
        Text(title).font(.system(size: labelSize, weight: .medium)).foregroundStyle(isActive ? .white : Color(hex: 0xC3CCD8))
            .fixedSize().offset(y: (35.5 - middle) * scale)
    }

    private func label(_ node: SwarmNode) -> String {
        switch node {
        case .universe: return "Pick universe"
        case .swarm: return "Agent Swarm, always on"
        case .shortlist:
            guard let shortlisted else { return hasReport ? "Shortlist, count not available" : "Shortlist, loading" }
            return "Shortlist, \(shortlisted) \(shortlisted == 1 ? "pick" : "picks")"
        case .strategy: return "Your strategy"
        case .agent: return agentName
        case .picks: return "\(delivered) of \(AgentSwarmDemo.ticketCount) example picks ready"
        case .history: return "History"
        case .odds: return "Live odds"
        case .news: return "Injury news"
        }
    }
}

private struct SwarmPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.72 : 1)
    }
}

/// The dark band behind the illustration, from edge to edge.
private struct SwarmBand: View {
    var body: some View {
        Color(hex: 0x0C1016).opacity(0.33)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.05)).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.05)).frame(height: 1) }
    }
}

// MARK: - Agent

/// The agent's own head and color, looking wherever the example points it. The
/// gaze is animatable, so a turn that gets interrupted continues from its pose.
private struct SwarmFace: View, Animatable {
    let shape: Int
    let tint: Color
    var yaw: Double
    var pitch: Double
    var blink = 0.0

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(yaw, pitch) }
        set { (yaw, pitch) = (newValue.first, newValue.second) }
    }

    var body: some View {
        let frame = AgentFrame(yaw: yaw, pitch: pitch, roll: yaw * 0.26, blinkL: blink, blinkR: blink)
        let ink = AgentSilhouette.contrasting(tint)
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            let index = AgentProjection.safeIndex(shape)
            context.fill(AgentProjection.body(index: index, frame: frame), with: .linearGradient(
                Gradient(colors: [ink.mix(with: .white, by: 0.1), ink.mix(with: .black, by: 0.12)]),
                startPoint: CGPoint(x: -34, y: -48), endPoint: CGPoint(x: 20, y: 48)))
            context.fill(AgentProjection.eyes(index: index, frame: frame), with: .color(.white))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Drawing

/// One link, sampled once so a signal can travel it at an even speed.
private struct SwarmRoute {
    let path: Path
    let length: Double
    private let points: [CGPoint]
    private let reach: [Double]

    init(_ from: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ to: CGPoint) {
        path = Path { $0.move(to: from); $0.addCurve(to: to, control1: c1, control2: c2) }
        points = (0...40).map { step in
            let t = Double(step) / 40, s = 1 - t
            let (a, b, c, d) = (s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t)
            return CGPoint(x: a * from.x + b * c1.x + c * c2.x + d * to.x, y: a * from.y + b * c1.y + c * c2.y + d * to.y)
        }
        var total = 0.0
        reach = [0] + zip(points, points.dropFirst()).map { a, b in
            total += hypot(b.x - a.x, b.y - a.y)
            return total
        }
        length = total
    }

    init(_ from: CGPoint, _ to: CGPoint) { self.init(from, from, to, to) }

    func point(_ share: Double) -> CGPoint {
        let distance = min(1, max(0, share)) * length
        guard let end = reach.firstIndex(where: { $0 >= distance }), end > 0 else { return points[0] }
        let part = (distance - reach[end - 1]) / max(0.0001, reach[end] - reach[end - 1])
        let a = points[end - 1], b = points[end]
        return CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
    }

    func angle(_ share: Double) -> Angle {
        let a = point(share - 0.02), b = point(share + 0.02)
        return .radians(atan2(b.y - a.y, b.x - a.x))
    }
}

/// Paints one moment of the example in a 420 by 319 space. All motion comes
/// from the demo's clocks. `still` is Reduce Motion: every step is one frame.
private struct SwarmScene {
    static let size = CGSize(width: 420, height: 319)
    static let mint = Color(hex: 0x60F4B2), sky = Color(hex: 0x85C4FF)

    let demo: AgentSwarmDemo
    let still: Bool

    private var time: Double { still ? 0.5 : demo.clock }
    private var progress: Double { still ? 0.32 : demo.progress }

    // MARK: Agent

    /// The agent looks at the node the step is about.
    var gaze: (yaw: Double, pitch: Double) {
        switch demo.step {
        case .scanning: (-20, -24)
        case .shortlist: (20, -24)
        case .firstLook: (26, -24)
        case .fullBoard: (-26, -24)
        case .strategy: (-27, -8)
        case .history: (-24, 14)
        case .odds: (0, 18)
        case .news: (24, 14)
        case .picks: (27, -8)
        }
    }

    var blink: Double {
        guard !still, demo.step.rawValue % 3 == 2 else { return 0 }
        return 0.91 * Self.unit(1 - abs(progress - 0.81) * 12)
    }

    var bob: Double { still ? 0 : 2 * sin(time * 1.62) }

    // MARK: Routes

    private static func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    /// One link per step, in step order.
    private static let routes: [SwarmRoute] = [
        SwarmRoute(p(99, 63), p(185, 63)),
        SwarmRoute(p(234, 63), p(328, 63)),
        SwarmRoute(p(352, 86), p(352, 129), p(269, 100), p(224, 141)),
        SwarmRoute(p(66, 92), p(66, 129), p(151, 100), p(196, 141)),
        SwarmRoute(p(86, 165), p(181, 165)),
        SwarmRoute(p(185, 182), p(151, 225), p(66, 210), p(66, 246)),
        SwarmRoute(p(210, 218), p(210, 246)),
        SwarmRoute(p(235, 182), p(269, 225), p(354, 210), p(354, 246)),
        SwarmRoute(p(240, 165), p(331, 165))
    ]
    /// Two extra lanes into the swarm. It takes from the whole universe.
    private static let lanes = [
        SwarmRoute(p(85, 46), p(125, 40), p(142, 55), p(188, 52)),
        SwarmRoute(p(85, 80), p(125, 86), p(142, 71), p(188, 74))
    ]

    /// Links stop where an oval head would begin. A cross or a cloud is
    /// narrower there, so each link carries on out of sight behind the face.
    private static let tucks: [Path] = [p(224, 141), p(196, 141), p(181, 165), p(185, 182), p(235, 182), p(240, 165)].map { end in
        Path { $0.move(to: end); $0.addLine(to: p(210 + (end.x - 210) * 0.4, 165 + (end.y - 165) * 0.4)) }
    }
    private static let tuckSteps: [AgentSwarmDemo.Step] = [.firstLook, .fullBoard, .strategy, .history, .news, .picks]

    private static func ink(_ step: AgentSwarmDemo.Step) -> Color {
        switch step {
        case .scanning, .shortlist, .firstLook, .picks: Color(hex: 0x5FE6AF)
        default: Color(hex: 0x8CB9E6)
        }
    }

    private func strength(_ step: AgentSwarmDemo.Step) -> Double {
        let isSwarm = step == .scanning || step == .shortlist
        guard step == demo.step else { return isSwarm ? 0.54 : 0.32 }
        return isSwarm ? 0.85 : step == .picks ? 0.84 : 0.67
    }

    // MARK: Layers

    /// Everything that never moves.
    static func backdrop(_ context: GraphicsContext) {
        var dots = Path()
        for x in stride(from: 7.0, to: size.width, by: 14) {
            for y in stride(from: 7.0, to: size.height, by: 14) { dots.addEllipse(in: circle(p(x, y), 0.74)) }
        }
        context.fill(dots, with: .color(Color(hex: 0xD3EDFF).opacity(0.08)))
        glow(context, p(210, 63), 66, Color(hex: 0x22E18D), 0.29)
        glow(context, p(210, 165), 80, Color(hex: 0x398FFF), 0.37)
        glow(context, p(66, 63), 66, Color(hex: 0x398FFF), 0.21)
    }

    /// Links, the running research and the signal of the current step.
    func network(_ context: GraphicsContext) {
        links(context)
        research(context)
        signals(context)
        universe(context)
        hive(context)
        shortlist(context)
    }

    private func links(_ context: GraphicsContext) {
        let line = StrokeStyle(lineWidth: 1.5, lineCap: .round)
        for (path, step) in zip(Self.tucks, Self.tuckSteps) {
            context.stroke(path, with: .color(Self.ink(step).opacity(strength(step))), style: line)
        }
        for step in AgentSwarmDemo.Step.allCases {
            let route = Self.routes[step.rawValue]
            context.stroke(route.path, with: .color(Self.ink(step).opacity(strength(step))), style: line)
            let share = step == .firstLook || step == .fullBoard ? 0.49 : 0.54
            var mark = context
            let place = route.point(share)
            mark.translateBy(x: place.x, y: place.y)
            mark.rotate(by: route.angle(share))
            let arrow = Path { path in
                if step.isTwoWay {
                    path.addLines([Self.p(-3, -3), Self.p(-6, 0), Self.p(-3, 3)])
                    path.addLines([Self.p(3, -3), Self.p(6, 0), Self.p(3, 3)])
                } else {
                    path.addLines([Self.p(-3, -3.5), Self.p(0, 0), Self.p(-3, 3.5)])
                }
            }
            mark.stroke(arrow, with: .color(Self.ink(step).opacity(0.85)), style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
        }
    }

    /// Agent Swarm's own flow. It runs on the clock, not on the step, so it
    /// carries on through every part of the agent's review.
    private func research(_ context: GraphicsContext) {
        for lane in Self.lanes {
            context.stroke(lane.path, with: .color(Color(hex: 0x6BFFC1).opacity(0.24)), lineWidth: 1.25)
        }
        func signal(_ center: CGPoint, _ radius: Double, _ opacity: Double) {
            context.fill(Path(ellipseIn: Self.circle(center, radius * 2.6)), with: .color(Color(hex: 0x48ECAA).opacity(0.15 * opacity)))
            context.fill(Path(ellipseIn: Self.circle(center, radius)), with: .color(Color(hex: 0xA1FFDA).opacity(opacity)))
        }
        for i in 0..<9 {
            let f = Self.part(Double(i) / 9 + time / 2.75), g = 1 - f
            let lane = Double(i % 3 - 1)
            let y = 63 + lane * (17 * g * g * g + 69 * f * g * g + 24 * f * f * g + 11 * f * f * f)
            signal(Self.p(85 + 103 * f, y), i % 3 == 1 ? 2.4 : 1.85, min(1, sin(f * .pi) * 4))
        }
        for i in 0..<2 {
            let f = Self.part(Double(i) / 2 + time / 3.6)
            signal(Self.p(234 + 94 * f, 63), 2.85, min(1, sin(f * .pi) * 5))
        }
    }

    private func signals(_ context: GraphicsContext) {
        switch demo.step {
        case .scanning, .shortlist, .picks: break
        case .firstLook: signal(context, 0, 0.82, reversed: false, Self.mint)
        case .strategy: signal(context, 0, 0.82, reversed: false, Self.sky)
        case .fullBoard, .history, .odds, .news:
            // Its route runs toward the agent. The others run away from it.
            let inward = demo.step == .fullBoard
            signal(context, 0, 0.45, reversed: inward, Self.sky)
            signal(context, 0.5, 0.96, reversed: !inward, Self.mint)
        }
    }

    /// A question or an answer: a bright head, a fading tail and a ring where
    /// it arrives.
    private func signal(_ context: GraphicsContext, _ start: Double, _ end: Double, reversed: Bool, _ color: Color) {
        let route = Self.routes[demo.step.rawValue]
        let travel = Self.unit((progress - start) / (end - start))
        let place = reversed ? 1 - travel : travel
        let fade = min(1, sin(travel * .pi) * 4)
        if fade > 0.001 {
            for i in 0..<9 {
                let lag = Double(9 - i) * 1.95 / route.length
                context.fill(Path(ellipseIn: Self.circle(route.point(place + (reversed ? lag : -lag)), 0.8 + Double(i) * 0.24)),
                             with: .color(color.opacity((0.06 + 0.085 * Double(i)) * fade)))
            }
            let head = route.point(place)
            context.fill(Path(ellipseIn: Self.circle(head, 7.5)), with: .color(color.opacity(0.22 * fade)))
            let dot = Path(ellipseIn: Self.circle(head, 3.5))
            context.fill(dot, with: .color(Color(hex: 0xF1FFFB).opacity(fade)))
            context.stroke(dot, with: .color(color.opacity(fade)), lineWidth: 1)
        }
        let arrival = Self.unit((progress - end + 0.06) * 5)
        if arrival > 0, arrival < 1 {
            context.stroke(Path(ellipseIn: Self.circle(route.point(reversed ? 0 : 1), 2 + arrival * 11)),
                           with: .color(color.opacity(0.84 * sin(arrival * .pi))), lineWidth: 1.5)
        }
    }

    /// A slow galaxy of every game and prop.
    private func universe(_ context: GraphicsContext) {
        var c = context
        c.translateBy(x: 66, y: 63)
        for (rx, ry, tilt, color, opacity) in [(44.0, 20.0, -25.0, 0x6299BA, 0.27), (37, 26, 22, 0x77DCA7, 0.14)] {
            var orbit = c
            orbit.rotate(by: .degrees(tilt))
            orbit.stroke(Path(ellipseIn: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry)),
                         with: .color(Color(hex: color).opacity(opacity)), lineWidth: 1)
        }
        for i in 0..<135 {
            let r = sqrt((Double(i) + 0.5) / 135)
            let angle = Double(i) * 2.4 + 0.24 * time * (r < 0.5 ? 2 : 1)
            let x = 37 * r * cos(angle), y = 23 * r * sin(angle)
            c.fill(Path(ellipseIn: Self.circle(Self.p(x * 0.94 + y * 0.35, y * 0.94 - x * 0.35), 1 + Double(i % 5) * 0.21)),
                   with: .color(Color(hex: i % 4 == 0 ? 0x5DF4B0 : i % 3 == 0 ? 0xA0E2FF : 0x76ABDE)
                       .opacity(0.53 + 0.33 * sin(3 * angle + 7 * r))))
        }
    }

    private static let hexagon = [p(32, 5), p(55, 18.5), p(55, 45.5), p(32, 59), p(9, 45.5), p(9, 18.5)]

    private func hive(_ context: GraphicsContext) {
        let beat = Self.part(time / 1.42)
        context.stroke(Path(ellipseIn: Self.circle(Self.p(210, 63), 23 + beat * 12)),
                       with: .color(Color(hex: 0x51EDAC).opacity(0.37 * (1 - beat))), lineWidth: 1)
        var c = context
        c.translateBy(x: 182, y: 35)
        c.scaleBy(x: 0.875, y: 0.875)
        let outline = Path { $0.addLines(Self.hexagon); $0.closeSubpath() }
        c.fill(outline, with: .color(Color(hex: 0x123E31).opacity(0.46)))
        c.stroke(outline, with: .color(Color(hex: 0x53E69C).opacity(0.6)), lineWidth: 2)
        c.stroke(Path { path in
            for i in 0..<3 { path.addLines([Self.hexagon[i], Self.hexagon[i + 3]]) }
        }, with: .color(Color(hex: 0x53E69C).opacity(0.83)), lineWidth: 2)
        for node in Self.hexagon { c.fill(Path(ellipseIn: Self.circle(node, 4)), with: .color(Color(hex: 0x60ECAA))) }
        c.fill(Path(ellipseIn: Self.circle(Self.p(32, 32), 12)), with: .color(Color(hex: 0x1E714F)))
        c.fill(Path(ellipseIn: Self.circle(Self.p(32, 32), 6.8)), with: .color(Color(hex: 0xADFFDA)))
        context.fill(Path(ellipseIn: Self.circle(Self.p(210, 63), 5)),
                     with: .color(Color(hex: 0xDAFFEA).opacity(0.61 + 0.37 * cos(time * 4.42))))
        // The light beside "Always on".
        let lamp = Self.p(177, 101.3)
        context.fill(Path(ellipseIn: Self.circle(lamp, 4 + beat * 5)), with: .color(Color(hex: 0x57ECAB).opacity(0.43 * (1 - beat))))
        context.fill(Path(ellipseIn: Self.circle(lamp, 3.1)), with: .color(Color(hex: 0x57ECAB)))
    }

    /// The cards behind the count. The front one lights up as a pick reaches it.
    private func shortlist(_ context: GraphicsContext) {
        var c = context
        c.translateBy(x: 354, y: 63)
        func card(_ rect: CGRect, _ radius: Double, _ turn: Double, _ fill: Int, _ stroke: Int) {
            var layer = c
            layer.rotate(by: .degrees(turn))
            let path = Path(roundedRect: rect, cornerRadius: radius)
            layer.fill(path, with: .color(Color(hex: fill)))
            layer.stroke(path, with: .color(Color(hex: stroke)), lineWidth: 1)
        }
        card(CGRect(x: -29, y: -19, width: 43, height: 36), 8, -15, 0x18332F, 0x326453)
        card(CGRect(x: -20, y: -18, width: 45, height: 38), 8, -6, 0x1B4939, 0x42926E)
        let front = CGRect(x: -16, y: -17, width: 46, height: 40)
        card(front, 9, 0, 0x13352C, 0x5AD99F)
        let light = (0..<2).map { index -> Double in
            let near = max(0, (Self.part(Double(index) / 2 + time / 3.6) - 0.79) / 0.21)
            return near * near
        }.max() ?? 0
        c.stroke(Path(roundedRect: front, cornerRadius: 9), with: .color(Color(hex: 0x7DFFC9).opacity(0.95 * light)), lineWidth: 2)
    }

    // MARK: Tickets

    private static let ticket = Path { path in
        path.move(to: p(-15, -18))
        path.addLine(to: p(15, -18))
        path.addQuadCurve(to: p(19, -14), control: p(19, -18))
        path.addLine(to: p(19, -3))
        path.addCurve(to: p(19, 4), control1: p(14.3, -3), control2: p(14.3, 4))
        path.addLine(to: p(19, 14))
        path.addQuadCurve(to: p(15, 18), control: p(19, 18))
        path.addLine(to: p(-15, 18))
        path.addQuadCurve(to: p(-19, 14), control: p(-19, 18))
        path.addLine(to: p(-19, 4))
        path.addCurve(to: p(-19, -3), control1: p(-14.3, 4), control2: p(-14.3, -3))
        path.addLine(to: p(-19, -14))
        path.addQuadCurve(to: p(-15, -18), control: p(-19, -18))
        path.closeSubpath()
    }

    /// An empty slot, then tickets that fly out of the agent and stack up in it.
    func delivery(_ context: GraphicsContext) {
        var c = context
        c.translateBy(x: 354, y: 165)
        let count = demo.delivered
        if count == 0 {
            let slot = Path(roundedRect: CGRect(x: -24, y: -19, width: 48, height: 38), cornerRadius: 10)
            c.fill(slot, with: .color(.white.opacity(0.016)))
            c.stroke(slot, with: .color(Color(hex: 0x869AAB).opacity(0.64)), style: StrokeStyle(lineWidth: 1.45, dash: [3, 4]))
        } else {
            Self.glow(c, .zero, 58, Color(hex: 0x22E18D), 0.29)
        }
        guard demo.step == .picks else { return }

        let since = demo.sinceLanding ?? 1
        let flash = Self.unit(since / AgentSwarmDemo.settled)
        let bounce = still ? 0 : sin(flash * .pi) * (1 - flash)
        let last = AgentSwarmDemo.ticketCount - 1
        // How far the pile has fanned out, in tickets.
        let fan = still ? Double(max(0, count - 1)) : (1...last).reduce(0) { $0 + demo.opening(for: $1) }
        for i in 0...last {
            var paper = c
            let slot = Double(i)
            switch demo.ticket(i) {
            case .waiting: continue
            case .flying(let part):
                // Reduce Motion skips the trip. The ticket is there or it is not.
                if still { continue }
                let travel = part * part * (3 - 2 * part)
                paper.opacity = min(1, 6 * part)
                paper.translateBy(x: -118 + (118 + slot * 6.5) * travel, y: -21 * sin(.pi * part))
                paper.rotate(by: .degrees(-30 + travel * (30 + slot * 9)))
                paper.scaleBy(x: 0.24 + 0.76 * travel, y: 0.24 + 0.76 * travel)
            case .landed:
                // Steps back as the next ticket comes in.
                let back = i == last ? 0 : still ? (i < count - 1 ? 1 : 0) : demo.opening(for: i + 1)
                let size = 1 - 0.08 * back + (i == count - 1 ? 0.25 * bounce : 0)
                paper.opacity = 1 - 0.28 * back
                paper.translateBy(x: (slot - fan / 2) * 13, y: -3 * back)
                paper.rotate(by: .degrees((slot - fan / 2) * 18))
                paper.scaleBy(x: size, y: size)
            }
            Self.draw(ticketIn: paper)
        }

        guard count > 0, !still, flash < 1 else { return }
        for i in 0..<9 {
            var spark = c
            spark.rotate(by: .degrees(Double(i) * 40 + 18))
            spark.translateBy(x: 23 + flash * 15, y: 0)
            spark.stroke(Path { $0.addLines([.zero, Self.p(4, 0)]) },
                         with: .color(Color(hex: i % 2 == 0 ? 0xCBFFE5 : 0x63F1B5).opacity(sin(.pi * flash))),
                         style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }

    private static func draw(ticketIn context: GraphicsContext) {
        context.fill(ticket, with: .linearGradient(Gradient(colors: [Color(hex: 0xA8FFDA), Color(hex: 0x47D69A)]),
                                                   startPoint: p(-19, -18), endPoint: p(19, 18)))
        context.stroke(ticket, with: .color(Color(hex: 0x112C24)), lineWidth: 1.5)
        context.stroke(Path { $0.addLines([p(-6, -3), p(-2, 1), p(6, -7)]) }, with: .color(Color(hex: 0x0A5036)),
                       style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
        context.stroke(Path { $0.addLines([p(-11, 9), p(11, 9)]) }, with: .color(Color(hex: 0x137D52)),
                       style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
    }

    // MARK: Helpers

    private static func unit(_ value: Double) -> Double { min(1, max(0, value)) }
    private static func part(_ value: Double) -> Double { value - value.rounded(.down) }

    private static func circle(_ center: CGPoint, _ radius: Double) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }

    private static func glow(_ context: GraphicsContext, _ center: CGPoint, _ radius: Double, _ color: Color, _ opacity: Double) {
        context.fill(Path(ellipseIn: circle(center, radius)), with: .radialGradient(
            Gradient(colors: [color.opacity(opacity), color.opacity(0)]), center: center, startRadius: 0, endRadius: radius))
    }
}
