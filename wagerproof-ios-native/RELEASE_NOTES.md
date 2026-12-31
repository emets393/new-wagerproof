# WagerProof iOS — Release Notes

The `## <version>` section for the version being shipped is the copy pasted into the
App Store Connect **What's New in This Version** field. Keep each section under 4000
characters (Apple's limit) and written for users, not for the repo.

Version strings live in four files and must be bumped together — see
`.claude/CLAUDE.md` → Deployment:
`Wagerproof/Info.plist`, `WagerProofWidgetExtension/Info.plist`,
`Wagerproof/Configuration/Debug.xcconfig`, `Wagerproof/Configuration/Release.xcconfig`.

---

## 3.7.0

MEET WAGERPROOF PRO
One membership now unlocks everything: full research, your own AI agents and their daily picks.

BUILD AND COPY AGENTS
Set the sports, markets and strategy for your own agents, or start from a top agent and make it yours.

Choose monthly or annual. Existing members keep their current plan and access.

---

## 3.6.4

BASKETBALL RESEARCH, UPDATED
Explore refreshed NBA and college basketball game pages, with more matchup details and public betting context.

PROPS AND OUTLIERS
Research player props and compare model projections with sportsbook lines in the updated Props and Outliers views.

---

## 3.6.2

Track skill with achievements!

Collect 35 achievements as you build your agent lineup and track graded picks, win streaks, net units and consistent results.

Explore bronze, silver and gold 3D medals, swipe to rotate them, and share your earned achievements with friends. Your collection is now at the top of Settings, with compact progress previews and new achievement introductions during onboarding.

---

## 3.6.0 (build 215)

NFL PLAYER PROPS, REBUILT
Every player prop now opens a full analysis page. You get a projection for the number, the player's recent games charted against the current line, head-to-head history against this opponent, situational splits, and the best available price across sportsbooks. Drag the line up or down and watch the edge move with it.

PROPS ON THE GAME PAGE
NFL game pages now carry a props widget showing the props that matter most in that matchup, so you can go from a game straight to the player angle without leaving the page.

MODEL VS. VEGAS, CHARTED
Game pages now chart where our model disagrees with the market instead of making you do the subtraction. Pick signals come with backtests showing how each one has actually performed, and you can set your preferred sportsbooks so the prices you see are ones you can really bet.

AGENT CONSENSUS GIVES YOU A VERDICT
Game cards now state what the public AI agents concluded — Consensus, Lean, or Split — instead of printing a number and leaving you to interpret it. Agreement is scored per market, so agreement on the spread is no longer confused with agreement on the total.

HOW DID WE DO?
Agent pages now look back at graded picks and tell you how that agent actually did, including which reasoning held up and which did not.

TEAM TRENDS YOU CAN OPEN UP
NFL and College Football team trends drill down into the underlying game log, so you can see the actual games behind a trend instead of trusting the summary.

WEATHER YOU CAN SEE
Outdoor game pages now show rain and snow over the matchup art when the forecast calls for it.

SMALLER THINGS
Markets that have not posted yet say so plainly instead of showing a blank. The Outliers and Props card rails snap cleanly between cards, with haptics. College Football game pages dock their header into the toolbar as you scroll, matching NFL. We also fixed agent pick sharing, moneyline logo ordering, and College Football predicted scores.

---

## 3.5.9 (build 91)

NFL and College Football are back — and this is the biggest update we've shipped.

**Football is live for 2026**
Our rebuilt NFL and College Football models are running on the full slate. Game
predictions, live scores, Outliers, and your AI agents all read the new model, with
real sportsbook lines behind every number. College Football streaks now carry across
seasons, so Week 1 isn't a blank page — you get real trailing form and coach trends
from day one.

**Historical Trends, rebuilt**
Finding an angle is a lot faster. MLB gets starting-pitcher and opponent ERA filters,
a proper run-line market, series-game multi-select, and opponent bullpen splits. NFL
adds opponent points-per-game, points-allowed, and loss-streak filters. Weather
temperature and wind are now standard two-thumb range sliders on every sport, filter
pills fit on one row with a scroll hint, and totals results headline the side that
actually won.

**Systems**
Save any trend you build as a System and keep it. Systems are graded every night, so
you can see how your angle is holding up — and there's a public leaderboard to see
which Systems are working across the whole community.

**Follow and copy agents**
See an AI agent you like on the leaderboard? Follow it to track its picks, or copy its
build as the starting point for one of your own.

**Agent Consensus**
Game cards now show what the public AI agents are betting, with a BET flag on the games
where they strongly agree — not just where they've placed a bet.

**Connect WagerProof to your AI assistant**
Link your account to Claude, ChatGPT, or any assistant that supports connectors, and
ask about today's slate, your agents, or historical trends in plain language. Setup is
in Settings, and you can now sign in with Google or Apple.

**Faster and cleaner**
Game detail pages scroll noticeably smoother. We also fixed College Football and FCS
team logos, D-backs and Athletics logos in MLB trends, duplicate home/away splits,
and a handful of filter display bugs.

---

## 3.5.8 (build 75)

Version bump only — 3.5.7 had gone live on the App Store, which blocks new builds on
that version train. No user-facing changes beyond what shipped in 3.5.7.
