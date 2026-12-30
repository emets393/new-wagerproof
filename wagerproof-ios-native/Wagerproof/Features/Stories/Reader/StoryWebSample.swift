#if DEBUG
import Foundation
import WagerproofModels

/// One sample story for the `-storyWebPreview` and `-storyFlowPreview` targets. The
/// real reader loads the published page by address; nothing ships from this file.
enum StoryWebSample {
    static let testID = "7B0B7C1E-5C0B-4F5E-9B43-0D6E6E7B8A11"

    struct GeneratedPreview: Decodable {
        let story: StoryPage
        let html: String
        let pushTitle: String
        let pushBody: String
    }
    static let generated: GeneratedPreview? = {
        guard let url = Bundle.main.url(forResource: "writer-preview", withExtension: "json", subdirectory: "StoryPreview"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(GeneratedPreview.self, from: data)
    }()
    static var previewID: UUID { generated?.story.id ?? UUID(uuidString: testID)! }

    // The Debug build includes the preview art. Inline it for loadHTMLString so
    // this test works offline and the reader never needs local file permissions.
    static let html: String = {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("StoryPreview"),
              var page = try? String(contentsOf: folder.appendingPathComponent("article.html"), encoding: .utf8)
        else { return "<p>Story preview missing. Rebuild the Debug app.</p>" }
        for name in ["mobile.webp", "desktop.webp", "mil-logo.png", "okc-logo.png", "wagerproofrawlogo.png"] {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { continue }
            page = page.replacingOccurrences(of: "{{\(name)}}", with: data.base64EncodedString())
        }
        if ProcessInfo.processInfo.arguments.contains("-storyBodyPreview") {
            page += "<script>window.addEventListener('load',()=>document.querySelector('.ticket').scrollIntoView())</script>"
        }
        return page
    }()

    /// A sample of what `get_story` returns, one per kind of bet.
    static func story(_ kind: String) -> StoryPage? {
        let teams = #""sport":"nba","game_id":"401810412","game_key":"nba|401810412","starts_at":"2026-12-30T01:10:00+00:00","matchup":"MIL @ OKC","away":{"name":"Milwaukee Bucks","abbr":"MIL"},"home":{"name":"Oklahoma City Thunder","abbr":"OKC"},"period":"full""#
        let (title, pick): (String, String) = switch kind {
        case "player": ("He has cleared this number in 8 of his last 10",
                        #""market":"prop","side":"over","line":29.5,"price":-112,"player":"Giannis Antetokounmpo","prop_market":"player_points","title":"Giannis Antetokounmpo Over 29.5 Points (-112)""#)
        case "over": ("The model and three signals all point up",
                      #""market":"total","side":"over","line":229.5,"price":-113,"title":"Over 229.5 (-113)""#)
        case "under": ("This referee crew keeps games low",
                       #""market":"total","side":"under","line":226.5,"price":-109,"title":"Under 226.5 (-109)""#)
        default: ("All 28 agents agreed on the Bucks–Thunder spread",
                  #""market":"spread","side":"away","line":12.5,"price":-110,"title":"Bucks Spread (+12.5)""#)
        }
        let intro = UserDefaults.standard.string(forKey: "storyRevealTitle") ?? "Big Play"
        let json = #"{"id":"\#(testID)","situation":"agent_consensus","title":"\#(title)","teaser":null,"dramatic_intro":true,"intro_title":"\#(intro)","has_picks":true,"picks_locked":false,"picks":[{\#(teams),\#(pick)}]}"#
        return try? JSONDecoder().decode(StoryPage.self, from: Data(json.utf8))
    }
}
#endif
