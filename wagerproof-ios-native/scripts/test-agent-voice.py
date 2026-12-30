"""Run the app's real Apple Intelligence bubble path locally on macOS 26+.

Pass a JSON array with title, factors, reason, streak and confidence fields.
For grouped tests, assign the same optional group key only to agents on
the exact same ticket. No network requests, credentials or account data needed.
"""
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
feed = root / "WagerproofKit/Sources/WagerproofStores/HomeFeed"
models = (feed / "HomeFeedModels.swift").read_text()
voice = (root / "Wagerproof/Features/Agents/Components/AgentVoice.swift").read_text()

# Compile the production functions without SwiftUI, Supabase or the screenshot
# harness (which disables Foundation Models). Fail if source boundaries move.
source = """import Foundation
import FoundationModels
struct HomePick {
    let title: String
    let id: String
    let agents: [AgentRef]
"""
source += models[models.index("    public struct AgentRef"):models.index("    public struct Prop:")] + "}\n"
source += voice[voice.index("enum AgentVoice"):voice.index("    /// Always lead")] + "}\n"
source += r"""
struct Row: Decodable {
    let title: String
    let factors: [String]?
    let reason: String
    let streak: Int
    let confidence: Int
    let group: String?
}

@main struct Replay {
    static func main() async throws {
        let model = SystemLanguageModel.default
        guard model.isAvailable, model.supportsLocale() else {
            fatalError("Local model or locale unavailable: \(model.availability)")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let rows = try JSONDecoder().decode([Row].self, from: data)
        let groups = Dictionary(grouping: rows.indices) { rows[$0].group.map { "group-" + $0 } ?? "single-\($0)" }
        for key in groups.keys.sorted(by: { groups[$0]![0] < groups[$1]![0] }) {
            let indices = groups[key]!
            let title = rows[indices[0]].title
            let agents = indices.map { i in
                let row = rows[i]
                precondition(row.title == title, "Mixed tickets in a group")
                var agent = HomePick.AgentRef(id: String(i), name: String(i), color: "", spriteIndex: nil)
                agent.insights = AgentInsight.options(title: title, factors: row.factors ?? [], reason: row.reason)
                agent.streak = row.streak
                agent.confidence = row.confidence
                return agent
            }
            let pick = HomePick(title: title, id: key, agents: agents)
            for agent in agents {
                let cue = AgentVoice.Cue(pick, agent)
                let line = await AgentVoice.pickLine(cue)
                let peer = cue.peer.map { "[agent \($0.id)] " } ?? ""
                print(agent.id, title, peer + line, separator: "\t")
                fflush(stdout)
            }
        }
    }
}
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "Replay.swift"
    binary = Path(tmp) / "replay"
    main.write_text(source)
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", feed / "AgentInsight.swift", main, "-o", binary], check=True)
    subprocess.run([binary, sys.argv[1]], check=True)
