#if DEBUG
import Foundation
import WagerproofModels

/// One sample story for the `-storyWebPreview` and `-storyFlowPreview` targets. The
/// real reader loads the published page by address; nothing ships from this file.
enum StoryWebSample {
    /// Output of `renderStoryPage` (app mode) for a real 2026-12-29 trigger, so the
    /// preview shows exactly what the website route will serve.
    static let html = #"""
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"><title>Every agent betting this spread is on the Bucks</title><meta name="description" content="Our agents rarely agree this completely. All 28 that bet this spread took the points with Milwaukee."><link rel="canonical" href="https://wagerproof.bet/stories/sample"><meta property="og:type" content="article"><meta property="og:title" content="Every agent betting this spread is on the Bucks"><meta property="og:description" content="Our agents rarely agree this completely. All 28 that bet this spread took the points with Milwaukee."><meta property="og:url" content="https://wagerproof.bet/stories/sample"><meta name="twitter:card" content="summary"><meta name="theme-color" content="#0A0A0A"><link rel="preconnect" href="https://fonts.googleapis.com"><link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700;800&display=swap" rel="stylesheet"><style>
:root{--green:#22C55E;--ink:#F8FAFC;--mute:#94A3B8;--card:#141414;--edge:#262626}
*{box-sizing:border-box}html,body{margin:0;background:#0A0A0A;color:var(--ink);font-family:Inter,system-ui,-apple-system,"Segoe UI",sans-serif;-webkit-text-size-adjust:100%}
main{max-width:620px;margin:0 auto;padding:22px 18px 40px;display:flex;flex-direction:column;gap:14px}
.meta{display:flex;align-items:center;gap:10px;flex-wrap:wrap}.chip{font-size:11px;font-weight:700;letter-spacing:.08em;border:1px solid;border-radius:999px;padding:5px 10px}.meta .when{font-size:12px;color:var(--mute)}
h1{margin:2px 0 0;font-size:26px;line-height:1.15;font-weight:800;letter-spacing:-.02em}
h2{margin:0 0 8px;font-size:20px;line-height:1.25;font-weight:800;letter-spacing:-.01em}
.card{background:var(--card);border:1px solid var(--edge);border-radius:20px;padding:16px;display:flex;flex-direction:column;gap:12px}
.kicker{font-size:11px;font-weight:700;letter-spacing:.08em;color:var(--mute);text-transform:uppercase}.kicker.green{color:var(--green)}
.big{display:flex;align-items:baseline;gap:10px;flex-wrap:wrap}.big .num{font-size:40px;font-weight:800;letter-spacing:-.02em;line-height:1}.big .txt{font-size:16px;font-weight:600}
.big.spread{justify-content:space-between}.big.spread>span{display:flex;align-items:baseline;gap:8px}.temp{font-size:15px;font-weight:700;color:var(--mute)}
.sub{margin:0;font-size:13px;color:var(--mute)}.body{margin:0;font-size:15px;line-height:1.55}.strong{font-size:17px;font-weight:700}
.teams{display:flex;align-items:center;gap:8px;font-size:17px;font-weight:700;flex-wrap:wrap}.teams.small{font-size:13px;font-weight:500;color:var(--mute);gap:6px}.at{color:var(--mute);font-weight:500;font-size:13px}
.badge{flex:none;border-radius:50%;background:#F1F5F9;color:#0A0A0A;font-weight:800;display:inline-flex;align-items:center;justify-content:center;overflow:hidden}.badge img{object-fit:contain}
.who{display:flex;align-items:center;gap:12px}.name{font-size:18px;font-weight:700;margin-bottom:4px}
.face{flex:none;border-radius:50%;background:#1F1F1F;color:var(--mute);font-weight:800;display:inline-flex;align-items:center;justify-content:center;overflow:hidden}.face img{object-fit:cover;width:100%;height:100%}
.play{display:flex;align-items:center;justify-content:space-between;gap:12px;background:rgba(34,197,94,.10);border:1px solid var(--green);border-radius:14px;padding:12px 14px}.pick{font-size:18px;font-weight:700;margin-top:2px}.price{font-size:16px;font-weight:700;color:var(--mute)}
.row{display:flex;align-items:center;gap:10px;font-size:14px;font-weight:600}.row.top{align-items:flex-start}.row svg{flex:none;margin-top:1px}.grow{flex:1}.dot{width:8px;height:8px;border-radius:50%;background:var(--green);flex:none}
.pill{font-size:12px;font-weight:700;color:var(--green);background:rgba(34,197,94,.12);border-radius:999px;padding:4px 9px;white-space:nowrap}
.tally{display:flex;flex-wrap:wrap;gap:5px}.tile{width:18px;height:18px;border-radius:5px;background:#3F3F46}.tile.on{background:var(--green)}
.dots{display:flex;gap:6px}.res{flex:1;max-width:30px;aspect-ratio:1;border-radius:50%;background:#3F3F46;color:var(--mute);font-size:11px;font-weight:800;display:flex;align-items:center;justify-content:center}.res.w{background:var(--green);color:#052E16}
.games{display:grid;grid-template-columns:repeat(4,1fr);gap:8px}.game{background:#1C1C1C;border:1px solid var(--edge);border-radius:12px;padding:8px 6px;display:flex;flex-direction:column;align-items:center;gap:3px}.game .opp{font-size:11px;font-weight:700;color:var(--mute)}.game .score{font-size:13px;font-weight:700}.res-letter{font-size:11px;font-weight:800;color:#EF4444}.game.w .res-letter{color:var(--green)}
.meter{height:10px;border-radius:5px;background:#3F3F46;overflow:hidden}.meter span{display:block;height:100%;background:var(--green);border-radius:5px}
.bars{position:relative;height:138px;display:flex;align-items:flex-end;gap:5px}.bar{flex:1;display:flex;flex-direction:column;align-items:center;justify-content:flex-end;gap:4px;height:100%}.bar .val{font-size:10px;font-weight:600}.bar .val.miss{color:var(--mute)}.bar .fill{width:100%;border-radius:5px 5px 2px 2px;background:#3F3F46}.bar .fill.on{background:var(--green)}.bar .opp{font-size:9px;font-weight:600;color:var(--mute);height:14px}
.line{position:absolute;left:0;right:0;border-top:2px dashed #F8FAFC;opacity:.75}.line em{position:absolute;right:0;top:-16px;font-style:normal;font-size:10px;font-weight:700;background:#0A0A0A;padding:0 4px;border-radius:4px}
.gauge{position:relative;height:10px;border-radius:5px;background:linear-gradient(90deg,#3F3F46 50%,rgba(34,197,94,.35) 50%)}.gauge .mid{position:absolute;left:50%;top:-3px;bottom:-3px;width:2px;background:var(--mute)}.gauge .pin{position:absolute;top:-5px;width:20px;height:20px;margin-left:-10px;border-radius:50%;background:var(--green);border:3px solid #0A0A0A}
.gauge-labels{display:flex;justify-content:space-between;font-size:11px;color:var(--mute);padding-left:50%}
.field{width:100%;height:auto;display:block;border-radius:14px}.gust{animation:blow 2.4s linear infinite}.g2{animation-duration:1.8s}.g3{animation-duration:2.9s}@keyframes blow{to{stroke-dashoffset:-80}}
@media (prefers-reduced-motion:reduce){.gust{animation:none}}
.bands{display:flex;gap:3px}.bands span{flex:1;display:flex;flex-direction:column;gap:5px;font-size:11px;font-weight:500;color:var(--mute)}.bands i{height:8px;border-radius:4px;background:#3F3F46}.bands .on{color:var(--ink);font-weight:700}.bands .on i{background:#60A5FA}
.lock{align-items:center;text-align:center;border-color:var(--green)}.lock .strong{font-size:18px}
.cta{display:inline-flex;align-items:center;justify-content:center;height:50px;padding:0 26px;border-radius:14px;background:var(--green);color:#052E16;font-weight:800;font-size:15px;text-decoration:none}
.article{padding:6px 2px}.article .body+.body{margin-top:12px}.article .body{font-size:16px;line-height:1.65;color:#E2E8F0}
.also{font-size:13px;font-weight:700;color:var(--mute);letter-spacing:.06em;text-transform:uppercase;margin-top:8px}
.foot{font-size:11px;color:var(--mute);text-align:center;padding-top:2px}
nav{max-width:620px;margin:0 auto;padding:14px 18px 0;display:flex;align-items:center;justify-content:space-between}nav a{color:var(--ink);text-decoration:none;font-weight:800;font-size:17px}nav a.small{font-size:13px;font-weight:600;color:var(--mute)}
</style></head><body><main><div class="meta"><span class="chip" style="color:#A855F7;border-color:#A855F7">AGENT CONSENSUS</span><span class="when">NBA · Tue, Dec 29, 8:10 PM ET</span></div><h1>Every agent betting this spread is on the Bucks</h1><section class="card"><div class="teams"><span class="badge" style="width:34px;height:34px"><img src="https://a.espncdn.com/i/teamlogos/nba/500/mil.png" alt="Milwaukee Bucks logo" width="27" height="27"></span><span>Bucks</span><span class="at">at</span><span class="badge" style="width:34px;height:34px"><img src="https://a.espncdn.com/i/teamlogos/nba/500/okc.png" alt="Oklahoma City Thunder logo" width="27" height="27"></span><span>Thunder</span></div><div class="sub">Spread</div><div class="play"><div><div class="kicker green">The play</div><div class="pick">Bucks Spread (+12.5)</div></div><span class="price">−111</span></div></section><section class="card"><div class="kicker">The agents</div><div class="big"><span class="num" style="color:#22C55E">28</span><span class="txt">agents are on this pick</span></div><p class="sub">Every agent betting this market took the same side.</p></section><section class="card"><div class="kicker">What else points this way</div><div class="row top"><svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#22C55E" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg><span class="grow">Our model (MIL +12.5)</span></div><div class="row top"><svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#22C55E" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg><span class="grow">3 hot agents on the same pick (9-6 over the last 10 days)</span></div><div class="row top"><svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#22C55E" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg><span class="grow">2 of the 2 top agents betting this are on this side (Jacob, PG NBA)</span></div></section><section class="card"><div class="kicker">The read</div><p class="body">Our agents rarely agree this completely. All 28 that bet this spread took the points with Milwaukee.</p><p class="body">Our own model lands on the same side, and so do 3 of the hottest agents on the board.</p></section><div class="foot">Numbers as of Tue, Dec 29, 4:40 PM ET. Lines move.</div></main></body></html>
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
