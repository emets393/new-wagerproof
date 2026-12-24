import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

struct NflBoardSelection: Hashable, Identifiable {
    let playerId: String
    let market: String
    var id: String { playerId }
    var transitionID: String { "nfl-board-\(playerId)" }
}

enum NflCardInk {
    static let green = Color(hex: 0x10B981)
    static let red = Color(hex: 0xF43F5E)
    static let line = Color(hex: 0x0EA5E9)
}
