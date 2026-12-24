import SpriteKit
import SwiftUI
import UIKit

/// The scene advances the original activity and walking simulation. Only the
/// mascot moves within this node, so the name and status stay level.
@MainActor
final class PixelOfficeAgentNode: SKSpriteNode {

    // MARK: - Stable identity

    private let avatarIndex: Int
    private let seed: Int
    private let mascot = SKNode()
    private let silhouette = SKShapeNode()
    private let eyes = SKShapeNode()
    private let unit = PixelOfficeGeo.frameWidth / 100

    // MARK: - Simulation state (map space, RN top-down coords)
    //
    // All positions are in the 0..864 / 0..800 map coordinate space the RN
    // source uses (y grows downward). The scene flips Y when placing the node.

    var mapX: CGFloat = 0
    var mapY: CGFloat = 0
    var targetX: CGFloat = 0
    var targetY: CGFloat = 0
    var fromX: CGFloat = 0
    var fromY: CGFloat = 0
    var toX: CGFloat = 0
    var toY: CGFloat = 0

    var facing: String = "down"           // down | up | left | right
    var arrived: Bool = true
    var path: [GridCoord] = []
    var pathIdx: Int = 0
    var moveProgress: CGFloat = 0          // 0-1 between current tile centers

    var state: String = "idle"            // working | thinking | done | idle | error
    var isActive: Bool = true
    var claimedPointKey: String = ""
    var bubbleEmoji: String = ""

    private var currentAction: AgentAction?
    private var actionStart: TimeInterval = 0
    private var previousPose: AgentFrame?
    private var renderedPose: AgentFrame?

    /// Scene-Y lift applied to the center-anchored sprite so it foot-anchors to
    /// the map point like RN (`destY = y - FH + 8`). FH/2 - 8 = 24px.
    static let footAnchorLift: CGFloat = PixelOfficeGeo.frameHeight / 2 - 8

    // MARK: - Child nodes

    private let nameTagNode: SKNode
    private let statePillNode: SKShapeNode
    private let statePillLabel: SKLabelNode
    private let nameLabel: SKLabelNode
    private let bubbleNode: SKNode
    private let bubbleLabel: SKLabelNode

    // MARK: - Init

    init(
        avatarIdx: Int,
        displayName: String,
        emoji: String,
        accentColorHex: String?
    ) {
        avatarIndex = avatarIdx
        seed = displayName.utf8.reduce(avatarIdx * 53) { ($0 * 31 + Int($1)) % 997 }
        // The generic HQ demo has no saved colors. Real agents supply their
        // own color, including older gradient pairs.
        let samples = ["#5267ed", "#e34976", "#008f78", "#9d56ef", "#f28c22", "#228cca", "#c53bab", "#da5753"]
        let raw = accentColorHex ?? samples[samples.indices.contains(avatarIdx) ? avatarIdx : 0]
        let accentColor = UIColor(AgentSilhouette.contrasting(AgentColorPalette.primary(for: raw)))

        // ── Name tag container ──
        // Font/box sizes are in scene space (the 864-wide map), which the card
        // scales down to ~0.43×, so these read smaller on screen — sized up here
        // for legibility above the sprite's head.
        nameTagNode = SKNode()
        statePillLabel = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        statePillLabel.fontSize = 13
        statePillLabel.fontColor = .white
        statePillLabel.text = "WORKING"
        statePillLabel.verticalAlignmentMode = .center
        statePillLabel.horizontalAlignmentMode = .center

        statePillNode = SKShapeNode(rectOf: CGSize(width: 84, height: 21), cornerRadius: 5)
        statePillNode.fillColor = PixelOfficeStateColor.working
        statePillNode.strokeColor = .clear
        statePillNode.addChild(statePillLabel)

        nameLabel = SKLabelNode(fontNamed: "AvenirNext-Bold")
        nameLabel.fontSize = 15
        nameLabel.fontColor = UIColor(red: 0xe0 / 255.0, green: 0xe4 / 255.0, blue: 0xec / 255.0, alpha: 1)
        nameLabel.verticalAlignmentMode = .center
        nameLabel.horizontalAlignmentMode = .center
        nameLabel.text = emoji.isEmpty ? displayName : "\(emoji) \(displayName)"
        if (nameLabel.text?.count ?? 0) > 13 {
            nameLabel.text = String(nameLabel.text!.prefix(12)) + "…"
        }

        let nameBox = SKShapeNode(rectOf: CGSize(width: 116, height: 22), cornerRadius: 4)
        nameBox.fillColor = UIColor(red: 0x0a / 255.0, green: 0x0c / 255.0, blue: 0x12 / 255.0, alpha: 0.85)
        nameBox.strokeColor = accentColor
        nameBox.lineWidth = 1.5
        nameBox.addChild(nameLabel)

        statePillNode.position = CGPoint(x: 0, y: 82)
        nameBox.position = CGPoint(x: 0, y: 56)
        nameTagNode.addChild(statePillNode)
        nameTagNode.addChild(nameBox)
        // Render the tag (and bubble) above the office foreground (z=4) so a
        // walking agent's label is never occluded by plants/chairs. zPosition
        // is relative to the parent, so this sits ~100 above the agent's z.
        nameTagNode.zPosition = 100

        // ── Speech bubble (dormant unless a named activity assigns an emoji) ──
        bubbleNode = SKNode()
        let bubbleBg = SKShapeNode(circleOfRadius: 15)
        bubbleBg.fillColor = UIColor(white: 1, alpha: 0.92)
        bubbleBg.strokeColor = UIColor(white: 0, alpha: 0.15)
        bubbleBg.lineWidth = 1
        bubbleLabel = SKLabelNode(fontNamed: "AppleColorEmoji")
        bubbleLabel.fontSize = 17
        bubbleLabel.verticalAlignmentMode = .center
        bubbleLabel.horizontalAlignmentMode = .center
        bubbleBg.addChild(bubbleLabel)
        bubbleNode.addChild(bubbleBg)
        bubbleNode.position = CGPoint(x: 0, y: 108)
        bubbleNode.zPosition = 100
        bubbleNode.isHidden = true

        super.init(
            texture: nil,
            color: .clear,
            size: CGSize(width: PixelOfficeGeo.frameWidth, height: PixelOfficeGeo.frameHeight)
        )
        // AgentProjection works in a 100-point, Y-down coordinate space.
        // Flip only this container so the labels remain upright.
        mascot.xScale = unit
        mascot.yScale = -unit
        silhouette.fillColor = accentColor
        eyes.fillColor = .white
        eyes.zPosition = 0.001
        for layer in [silhouette, eyes] {
            layer.strokeColor = .clear
            layer.lineWidth = 0
            mascot.addChild(layer)
        }
        addChild(mascot)
        addChild(nameTagNode)
        addChild(bubbleNode)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("PixelOfficeAgentNode does not support NSCoder")
    }

    // MARK: - State / render

    /// Update the logical state plus the name-tag pill color + label. Movement
    /// targeting (claim a point, compute the A* path) is the scene's job —
    /// see `PixelOfficeScene.setAgentState`.
    func setState(_ newState: String, label: String) {
        state = newState
        statePillNode.fillColor = PixelOfficeStateColor.forState(newState)
        statePillLabel.text = label
    }

    private var faceAction: AgentAction {
        guard isActive else { return .sleeping }
        guard arrived else { return .idle }
        switch state {
        case "working": return .working
        case "thinking": return .curious
        case "error": return .failed
        case "done": return claimedPointKey.isEmpty ? .happy : .done
        default: return .idle
        }
    }

    /// Reuse the same two shape nodes for each frame. Walking only
    /// biases the gaze and adds a small hop to the projected pose.
    func applyPose(at time: TimeInterval, reduced: Bool) {
        let action = faceAction
        if action != currentAction {
            actionStart = time
            previousPose = renderedPose
            currentAction = action
        }
        let age = time - actionStart
        var frame = AgentChoreography.frame(time: time, seed: seed, action: action, age: age,
                                            compact: true, reduced: reduced)
        if !reduced {
            if !arrived {
                let stride = sin(time * 8 + Double(seed))
                frame.yaw = facing == "left" ? -32 : (facing == "right" ? 32 : 0)
                frame.pitch = facing == "up" ? -20 : 4
                frame.roll = 7 * stride
                frame.y -= 10 * abs(stride)
            }
            if let previousPose, age < 0.24 {
                frame = previousPose.blend(to: frame, fraction: age / 0.24)
            }
        }
        guard renderedPose != frame else { return }
        renderedPose = frame
        silhouette.path = AgentProjection.body(index: avatarIndex, frame: frame).cgPath
        eyes.path = AgentProjection.eyes(index: avatarIndex, frame: frame).cgPath
        mascot.position = CGPoint(x: CGFloat(frame.x) * unit, y: -CGFloat(frame.y) * unit)
    }

    /// Push the simulation position into the SpriteKit node + depth-sort by Y
    /// (agents lower on screen draw in front) and toggle the speech bubble.
    func syncSceneNode() {
        // RN anchors the character at its feet — `destY = y - FH + 8` (top-left),
        // so the sprite center sits FH/2 - 8 = 24px above the map point (toward
        // the top of the map). We center-anchor here, so lift the node by that
        // same amount; without it agents render ~24px too low (feet sinking below
        // their desks/seats). Particles/laptops keep the plain flip — RN draws
        // those un-anchored.
        position = CGPoint(x: mapX, y: PixelOfficeGeo.mapHeight - mapY + Self.footAnchorLift)
        // Keep agents between the laptop layer (z=2) and foreground (z=4).
        zPosition = 3 + (mapY / PixelOfficeGeo.mapHeight) * 0.9
        let showBubble = arrived && !bubbleEmoji.isEmpty
        bubbleNode.isHidden = !showBubble
        if showBubble { bubbleLabel.text = bubbleEmoji }
    }

    /// De-collision offset applied to the floating name tag by the scene's label
    /// relaxation so neighbouring tags don't overlap. (0,0) = directly above the
    /// head. Driven each frame in `PixelOfficeScene.relaxLabels`.
    var nameTagOffset: CGPoint {
        get { nameTagNode.position }
        set { nameTagNode.position = newValue }
    }
}
