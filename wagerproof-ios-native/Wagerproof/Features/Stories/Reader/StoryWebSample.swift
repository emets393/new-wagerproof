#if DEBUG
import Foundation
import WagerproofModels

/// One sample story page for the `-storyWebPreview` screenshot target. The real
/// reader loads the published page by address; nothing ships from this file.
enum StoryWebSample {
    static let html = #"""
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700;800&display=swap" rel="stylesheet"><style>html,body{margin:0;background:#0A0A0A}</style></head><body><div style="max-width: 520px; margin: 0 auto; box-sizing: border-box; padding: 28px 18px 32px; background: #0A0A0A; color: #F8FAFC; font-family: Inter, system-ui, sans-serif; display: flex; flex-direction: column; gap: 14px">
<div style="display: flex; align-items: center; gap: 10px">
<span style="font-size: 11px; font-weight: 700; letter-spacing: 0.08em; color: #A855F7; border: 1px solid #A855F7; border-radius: 999px; padding: 5px 10px">AGENT CONSENSUS</span>
<span style="font-size: 12px; color: #94A3B8">NBA · Tonight</span>
</div>
<h1 style="margin: 2px 0 0; font-size: 26px; line-height: 1.15; font-weight: 800; letter-spacing: -0.02em">Every agent betting this spread is on the Bucks</h1>
<div style="background: #141414; border: 1px solid #262626; border-radius: 20px; padding: 16px; display: flex; flex-direction: column; gap: 12px"><div style="display: flex; flex-direction: column; gap: 8px"><div style="display: flex; align-items: center; gap: 8px; font-size: 17px; font-weight: 700"><span style="width: 34px; height: 34px; flex: none; border-radius: 50%; background: #F1F5F9; display: flex; align-items: center; justify-content: center"><img src="https://a.espncdn.com/i/teamlogos/nba/500/mil.png" alt="Bucks logo" style="width: 27px; height: 27px; object-fit: contain"></span><span>Bucks</span><span style="color: #94A3B8; font-weight: 500; font-size: 13px">at</span><span style="width: 34px; height: 34px; flex: none; border-radius: 50%; background: #F1F5F9; display: flex; align-items: center; justify-content: center"><img src="https://a.espncdn.com/i/teamlogos/nba/500/okc.png" alt="Thunder logo" style="width: 27px; height: 27px; object-fit: contain"></span><span>Thunder</span></div><span style="font-size: 13px; color: #94A3B8">Spread</span></div><div style="display: flex; align-items: center; justify-content: space-between; background: rgba(34,197,94,0.10); border: 1px solid #22C55E; border-radius: 14px; padding: 12px 14px">
<div style="display: flex; flex-direction: column; gap: 2px"><span style="font-size: 11px; font-weight: 700; letter-spacing: 0.08em; color: #22C55E">THE PLAY</span><span style="font-size: 18px; font-weight: 700">Bucks Spread (+12.5)</span></div>
<span style="font-size: 16px; font-weight: 700; color: #94A3B8">−110</span>
</div></div>
<div style="background: #141414; border: 1px solid #262626; border-radius: 20px; padding: 16px; display: flex; flex-direction: column; gap: 12px"><div style="font-size: 11px; font-weight: 700; letter-spacing: 0.08em; color: #94A3B8">THE AGENTS</div><div style="display: flex; align-items: baseline; gap: 10px; flex-wrap: wrap"><span style="font-size: 40px; font-weight: 800; letter-spacing: -0.02em; color: #22C55E">21</span><span style="font-size: 16px; font-weight: 600">agents are on this pick</span></div></div>
<div style="background: #141414; border: 1px solid #262626; border-radius: 20px; padding: 16px; display: flex; flex-direction: column; gap: 12px"><div style="font-size: 11px; font-weight: 700; letter-spacing: 0.08em; color: #94A3B8">HOT AGENTS</div><div style="display: flex; align-items: baseline; gap: 10px; flex-wrap: wrap"><span style="font-size: 40px; font-weight: 800; letter-spacing: -0.02em; color: #22C55E">3</span><span style="font-size: 16px; font-weight: 600">hot agents are on this pick</span></div><span style="font-size: 13px; color: #94A3B8">Picks like this are 9-6 over the last 10 days.</span></div>
<div style="background: #141414; border: 1px solid #262626; border-radius: 20px; padding: 16px; display: flex; flex-direction: column; gap: 12px"><div style="font-size: 11px; font-weight: 700; letter-spacing: 0.08em; color: #94A3B8">WHAT ELSE POINTS THIS WAY</div><div style="display: flex; gap: 10px; align-items: flex-start"><svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#22C55E" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="flex: none; margin-top: 1px"><path d="M5 12.5l4.5 4.5L19 7.5"></path></svg><div style="display: flex; flex-direction: column; gap: 2px"><span style="font-size: 14px; font-weight: 600">Our model is on the Bucks</span><span style="font-size: 12px; color: #94A3B8">Model makes this spread closer than 12.5</span></div></div><div style="display: flex; gap: 10px; align-items: flex-start"><svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#22C55E" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="flex: none; margin-top: 1px"><path d="M5 12.5l4.5 4.5L19 7.5"></path></svg><div style="display: flex; flex-direction: column; gap: 2px"><span style="font-size: 14px; font-weight: 600">Jacob, ranked #2 on the leaderboard, is on it</span><span style="font-size: 12px; color: #94A3B8">277-220 all time</span></div></div></div>
<div style="background: #141414; border: 1px solid #262626; border-radius: 20px; padding: 16px; display: flex; flex-direction: column; gap: 12px"><div style="font-size: 11px; font-weight: 700; letter-spacing: 0.08em; color: #94A3B8">THE READ</div><p style="margin: 0; font-size: 15px; line-height: 1.5; color: #F8FAFC">Agents rarely agree this completely. All 21 that bet this spread took the points with Milwaukee, and our own model lands on the same side.</p></div>
<div style="font-size: 11px; color: #94A3B8; text-align: center; padding-top: 2px">Agent picks as of 11:40 AM ET</div>
</div></body></html>
"""#

    /// A sample of what `get_story` returns, one per kind of bet.
    static func story(_ kind: String) -> StoryPage? {
        let teams = #""sport":"nba","game_id":"401810412","game_key":"nba|401810412","starts_at":"2026-12-30T01:00:00+00:00","matchup":"MIL @ OKC","away":{"name":"Milwaukee Bucks","abbr":"MIL"},"home":{"name":"Oklahoma City Thunder","abbr":"OKC"},"period":"full""#
        let (title, pick): (String, String) = switch kind {
        case "player": ("He has cleared this number in 8 of his last 10",
                        #""market":"prop","side":"over","line":29.5,"price":-112,"player":"Giannis Antetokounmpo","prop_market":"player_points","title":"Giannis Antetokounmpo Over 29.5 Points (-112)""#)
        case "over": ("The model and three signals all point up",
                      #""market":"total","side":"over","line":229.5,"price":-113,"title":"Over 229.5 (-113)""#)
        case "under": ("This referee crew keeps games low",
                       #""market":"total","side":"under","line":226.5,"price":-109,"title":"Under 226.5 (-109)""#)
        default: ("Every agent betting this spread is on the Bucks",
                  #""market":"spread","side":"away","line":12.5,"price":-110,"title":"Bucks Spread (+12.5)""#)
        }
        let intro = UserDefaults.standard.string(forKey: "storyRevealTitle") ?? "Big Play"
        let json = #"{"id":"7B0B7C1E-5C0B-4F5E-9B43-0D6E6E7B8A11","situation":"agent_consensus","title":"\#(title)","teaser":null,"dramatic_intro":true,"intro_title":"\#(intro)","has_picks":true,"picks_locked":false,"picks":[{\#(teams),\#(pick)}]}"#
        return try? JSONDecoder().decode(StoryPage.self, from: Data(json.utf8))
    }
}
#endif
