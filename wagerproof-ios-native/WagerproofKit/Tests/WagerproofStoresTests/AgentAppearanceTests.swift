import XCTest
import WagerproofModels
@testable import WagerproofServices
import WagerproofStores

final class AgentAppearanceTests: XCTestCase {
    private func agent(sprite: Int? = nil) -> Agent {
        Agent(id: UUID().uuidString, userId: UUID().uuidString, name: "Example",
              avatarEmoji: "🎯", avatarColor: "gradient:#6366f1,#ec4899",
              preferredSports: [.nfl], archetype: nil, createdAt: "", updatedAt: "",
              spriteIndexOverride: sprite)
    }

    func testCopyKeepsResolvedShapeAndGradient() {
        for source in [agent(sprite: 0), agent(sprite: 7), agent()] {
            let draft = AgentCreationStore.Draft.copying(fromPublicAgent: source)
            XCTAssertEqual(draft.spriteIndex, source.spriteIndex)
            XCTAssertEqual(draft.avatarColor, source.avatarColor)
            XCTAssertEqual(draft.avatarEmoji, source.avatarEmoji)
            XCTAssertFalse(draft.autoGenerate)
        }
    }

    @MainActor
    func testAlreadySubmittedDraftCannotCreateAgain() async {
        let store = AgentCreationStore()
        let saved = agent(sprite: 4)
        store.submitState = .submitting
        let pending = await store.submit(autoModeForcedOff: false)
        XCTAssertNil(pending)
        store.submitState = .succeeded(saved)
        let result = await store.submit(autoModeForcedOff: false)
        XCTAssertEqual(result, saved)
    }

    func testPendingShapeIsOwnerScopedAndRetriesOnlyUpdate() async {
        let source = agent()
        // An explicit choice equal to the legacy hash must still persist.
        let choice = source.spriteIndex
        let failed = AgentShapeSync { _, _ in throw URLError(.notConnectedToInternet) }
        let local = await failed.save(choice, for: source)
        XCTAssertEqual(local.spriteIndexOverride, choice)
        let other = await failed.resolve(source, owner: UUID().uuidString)
        XCTAssertNil(other.spriteIndexOverride)

        // A new instance simulates re-launching with an unsynced choice.
        let restored = AgentShapeSync { id, index in
            XCTAssertEqual(id, source.id.lowercased())
            XCTAssertEqual(index, choice)
            return local
        }
        let rows = await restored.reconcile([source], owner: source.userId.lowercased())
        XCTAssertEqual(rows.first?.spriteIndexOverride, choice)
        await restored.finishWrite(for: source.id)
        let afterSave = await restored.resolve(source, owner: source.userId)
        XCTAssertNil(afterSave.spriteIndexOverride)
    }

    func testSettingsChoiceWinsOverUnsentCreationRetry() async {
        let source = agent()
        let failed = AgentShapeSync { _, _ in throw URLError(.notConnectedToInternet) }
        _ = await failed.save(1, for: source)
        let sync = AgentShapeSync { _, _ in
            XCTFail("Settings must supersede an old retry")
            return source
        }
        await sync.beginEdit(source.id)
        _ = await sync.reconcile([source], owner: source.userId)
        var changed = source
        changed.spriteIndexOverride = 6
        await sync.endEdit(source.id, saved: changed)
        let rows = await sync.reconcile([source], owner: source.userId)
        XCTAssertNil(rows.first?.spriteIndexOverride)
        await sync.finishWrite(for: source.id)
    }
}
