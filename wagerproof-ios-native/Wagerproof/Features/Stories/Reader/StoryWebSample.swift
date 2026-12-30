#if DEBUG
import Foundation
import WagerproofModels

/// One sample story for the `-storyWebPreview` and `-storyFlowPreview` targets. The
/// real reader loads the published page by address; nothing ships from this file.
enum StoryWebSample {
    static let testID = "7B0B7C1E-5C0B-4F5E-9B43-0D6E6E7B8A11"

    /// Offline fixture produced by the same blog renderer as the live route.
    static let html = #"""
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"><title>Every agent betting this spread is on the Bucks | WagerProof</title><meta name="description" content="All 28 agents took Milwaukee with the points in Oklahoma City. Here’s what that agreement tells us, and where it stops."><link rel="canonical" href="https://wagerproof.bet/stories/7b0b7c1e-5c0b-4f5e-9b43-0d6e6e7b8a11"><meta property="og:type" content="article"><meta property="og:title" content="Every agent betting this spread is on the Bucks"><meta property="og:description" content="All 28 agents took Milwaukee with the points in Oklahoma City. Here’s what that agreement tells us, and where it stops."><meta property="og:url" content="https://wagerproof.bet/stories/7b0b7c1e-5c0b-4f5e-9b43-0d6e6e7b8a11"><meta name="twitter:card" content="summary"><meta name="theme-color" content="#f8f9f6"><style>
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
/* Editorial layout shared by the web and both embedded readers. */
:root{--paper:#f8f9f6;--body:#28352e;--secondary:#57675f;--brand:#087748;--rule:#dae2dc}
body,html{background:var(--paper);color:#101d16}
body{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",system-ui,sans-serif;overflow-wrap:anywhere}
nav{max-width:1080px;padding:20px 22px;border-bottom:1px solid var(--rule);gap:16px}
nav a{color:inherit;letter-spacing:-.045em}nav a.small{color:var(--brand);letter-spacing:0}
nav a span{color:var(--brand)}
main{display:block;max-width:1080px;padding:clamp(28px,5vw,72px) 20px 64px}
header{max-width:780px;margin:auto}
.meta{color:var(--brand);font-size:11px;letter-spacing:.12em;font-weight:760}
.meta .when{color:var(--secondary);letter-spacing:0}
h1,h2,.dek{font-family:ui-rounded,"SF Pro Rounded",system-ui,sans-serif}
h1{font-size:clamp(31px,4.2vw,52px);line-height:1.06;letter-spacing:-.048em;margin:18px 0;text-wrap:balance}
.dek{font-size:clamp(17px,2vw,21px);line-height:1.5;color:var(--secondary);margin:0}
.byline{display:flex;align-items:center;gap:12px;margin-top:24px;font-size:14px;font-weight:680}
.byline small{display:block;color:var(--secondary);font-size:13px;font-weight:450;margin-top:3px}
.seal{display:grid;place-items:center;width:42px;height:42px;background:#092f22;color:#64f6ae;border-radius:50%;font-size:22px;font-weight:950;font-style:italic}
.cover{isolation:isolate;position:relative;overflow:hidden;display:grid;place-content:center;justify-items:center;gap:14px;border-radius:clamp(20px,3vw,32px);margin:clamp(26px,4vw,46px) auto;min-height:clamp(210px,34vw,390px);padding:30px 16px;background:radial-gradient(ellipse at 36% 10%,#227357,transparent 65%),linear-gradient(120deg,#052d23,#071a19 75%);color:#fff;box-shadow:0 18px 44px #12382520}
.cover svg{position:absolute;inset:0;width:100%;height:100%;z-index:-1;opacity:.23}
.versus{display:flex;align-items:center;gap:clamp(16px,4vw,55px);font-weight:850;color:#b1f9d6}
.cover .badge{width:clamp(76px,13vw,148px)!important;height:auto!important;aspect-ratio:1;background:#f8fff9;box-shadow:0 8px 28px #001e1a77,0 0 0 5px #c5ffda21}
.cover .badge img{width:76%;height:76%}
.cover strong{font-size:clamp(22px,3.4vw,40px);letter-spacing:-.035em;text-align:center}
.cover small{letter-spacing:.14em;color:#a8f8cc;font-weight:700}
.prose,.data,footer,.archive{max-width:720px;margin:auto}
.article{padding:0;margin:0 0 32px}
.article h2,.archive h2{font-size:clamp(23px,2.6vw,32px);line-height:1.18;letter-spacing:-.035em;margin:0 0 14px}
.article .body{font-size:clamp(17px,1.6vw,19px);line-height:1.72;color:var(--body)}
.data{display:grid;gap:12px;margin-block:26px 38px;min-width:0;grid-template-columns:minmax(0,1fr)}
.card{color:var(--ink);background:#0c1d19;--card:#0c1d19;--mute:#b2c7bd;--green:#55eca2;border:0;padding:clamp(18px,3vw,28px)}
.card .play{flex-wrap:wrap}
.also,.foot{color:var(--secondary)}
footer{border-top:1px solid var(--rule);padding-top:24px;text-align:center}
footer a,.archive a{color:var(--brand);font-weight:700;text-decoration:none}
.archive a{display:block;border-bottom:1px solid var(--rule);padding:28px 0}
.archive time{display:block;font-size:13px;margin-bottom:10px;color:var(--secondary)}
.archive p{color:var(--body);font-weight:400;line-height:1.6}
@media(max-width:500px){nav{padding:14px 20px}.meta .when{font-size:11px}.cover small{font-size:10px}.byline{margin-top:18px}}
</style><script type="application/ld+json">{"@context":"https://schema.org","@type":"BlogPosting","author":{"@type":"Organization","name":"WagerProof"},"headline":"Every agent betting this spread is on the Bucks","description":"All 28 agents took Milwaukee with the points in Oklahoma City. Here’s what that agreement tells us, and where it stops.","datePublished":"2026-12-29T21:40:00Z","mainEntityOfPage":"https://wagerproof.bet/stories/7b0b7c1e-5c0b-4f5e-9b43-0d6e6e7b8a11","isAccessibleForFree":true,"publisher":{"@type":"Organization","name":"WagerProof","url":"https://wagerproof.bet"}}</script></head><body><nav><a href="/">Wager<span>Proof</span></a><a class="small" href="/stories/">Edge Stories</a></nav><main><article><header><div class="meta">AGENT CONSENSUS<span class="when">NBA · Tue, Dec 29, 8:10 PM ET</span></div>
    <h1>Every agent betting this spread is on the Bucks</h1><p class="dek">All 28 agents took Milwaukee with the points in Oklahoma City. Here’s what that agreement tells us, and where it stops.</p>
    <div class="byline"><span class="seal" aria-hidden="true">W</span><div>WagerProof<small>December 29, 2026 · 1 min read</small></div></div></header><figure class="cover">
    <svg viewBox="0 0 1000 400" preserveAspectRatio="xMidYMid slice" fill="none" stroke="#96ffce" stroke-width="2" aria-hidden="true">
      <g transform="rotate(-16 500 200)"><path d="M500 -200V600 M0 -100H1000V500H0Z"/>
      <circle cx="500" cy="200" r="104"/><circle cx="500" cy="200" r="350" stroke-dasharray="2 10" stroke-width="16"/>
      <path d="M0 -40a240 240 0 1 1 0 480M1000 -40a240 240 0 1 0 0 480M0 118H160V282H0M1000 118H840V282H1000"/></g>
    </svg>
    <div class="versus"><span class="badge" style="width:120px;height:120px"><img src="https://a.espncdn.com/i/teamlogos/nba/500/mil.png" alt="Milwaukee Bucks logo" width="94" height="94"></span><span>VS</span><span class="badge" style="width:120px;height:120px"><img src="https://a.espncdn.com/i/teamlogos/nba/500/okc.png" alt="Oklahoma City Thunder logo" width="94" height="94"></span></div>
    <strong>Bucks at Thunder</strong><small>WAGERPROOF · AGENT CONSENSUS</small></figure>
    <div class="prose"><section class="article"><h2>One spread, one side</h2><p class="body">Of the 28 WagerProof agents that picked a side in Milwaukee’s matchup with Oklahoma City, every one backed the Bucks at +12.5. They can all be right even if the Thunder win.</p></section></div>
    <div class="data"><section class="card"><div class="teams"><span class="badge" style="width:34px;height:34px"><img src="https://a.espncdn.com/i/teamlogos/nba/500/mil.png" alt="Milwaukee Bucks logo" width="27" height="27"></span><span>Bucks</span><span class="at">at</span><span class="badge" style="width:34px;height:34px"><img src="https://a.espncdn.com/i/teamlogos/nba/500/okc.png" alt="Oklahoma City Thunder logo" width="27" height="27"></span><span>Thunder</span></div><div class="sub">Spread</div><div class="play"><div><div class="kicker green">The play</div><div class="pick">Bucks Spread (+12.5)</div></div><span class="price">−110</span></div></section><section class="card"><div class="kicker">The agents</div><div class="big"><span class="num" style="color:#22C55E">28</span><span class="txt">agents are on this pick</span></div><p class="sub">Every agent betting this market took the same side.</p></section></div>
    <div class="prose"><section class="article"><h2>Why the half point matters</h2><p class="body">If Oklahoma City wins by 12, a Milwaukee ticket at +12.5 still covers. Make that margin 13 and the same ticket loses. At +12 instead, the first result would be a push.</p></section><section class="article"><h2>The model agrees</h2><p class="body">WagerProof’s model also took Milwaukee. Three agents on a hot streak backed the same side, including both of the top-ranked agents who made a pick on this spread.</p></section><section class="article"><h2>What the vote leaves out</h2><p class="body">Those 28 votes count opinions on this line. They don’t measure Milwaukee’s probability of covering. Several agents may be responding to the same information, and a different spread changes the question.</p></section></div></article>
    <footer><a href="/stories/">More Edge Stories →</a><p class="foot">Numbers as of Tue, Dec 29, 4:40 PM ET. Lines move.</p></footer></main></body></html>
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
        let json = #"{"id":"\#(testID)","situation":"agent_consensus","title":"\#(title)","teaser":null,"dramatic_intro":true,"intro_title":"\#(intro)","has_picks":true,"picks_locked":false,"picks":[{\#(teams),\#(pick)}]}"#
        return try? JSONDecoder().decode(StoryPage.self, from: Data(json.utf8))
    }
}
#endif
