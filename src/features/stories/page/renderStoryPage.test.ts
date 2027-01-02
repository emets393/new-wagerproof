import { describe, expect, it } from 'vitest';
import { logoUrl, parseRecord, renderStoryNotFound, renderStoryPage, type StoryPayload } from './renderStoryPage';

const pick = {
  sport: 'nba', starts_at: '2026-12-30T01:10:00+00:00', matchup: 'MIL @ OKC',
  away: { name: 'Milwaukee Bucks', abbr: 'MIL' }, home: { name: 'Oklahoma City Thunder', abbr: 'OKC' },
  market: 'spread', side: 'away', line: 12.5, price: -111, period: 'full', player: null, title: 'Bucks Spread (+12.5)',
};
const story = (over: Partial<StoryPayload> = {}, facts: Record<string, unknown> = {}, situation = 'agent_consensus'): StoryPayload => ({
  id: '7b0b7c1e-5c0b-4f5e-9b43-0d6e6e7b8a11', situation, title: 'Every agent is on the Bucks', published_at: '2026-12-29T21:40:00Z',
  teaser: 'Something rare lined up tonight.', has_picks: true, picks_locked: false,
  blocks: [
    { type: 'read', paragraphs: ['Short read.'] },
    { type: 'article', sections: [{ heading: 'What the edge is', paragraphs: ['Long article paragraph.'] }] },
  ],
  facts: { situation, subjects: [{ label: 'Milwaukee Bucks +12.5', game: 'MIL @ OKC', sport: 'nba', starts_at: pick.starts_at,
    reasons: [{ kind: 'model', text: 'Agrees: our model (MIL +12.5)', agrees: true }, { kind: 'signal', text: 'Against: a signal', agrees: false }],
    facts: { pick, agents_on_side: 28, agreement_pct: 100, record_wins: null, record_losses: null, ...facts } }] },
  ...over,
});
const app = { url: 'https://wagerproof.bet/stories/x' };
const web = { url: 'https://wagerproof.bet/stories/x' };

describe('renderStoryPage', () => {
  it('draws the play, the headline number and only the reasons that agree', () => {
    const html = renderStoryPage(story(), app);
    expect(html).toContain('<strong>Bucks +12.5</strong>');
    expect(html).toContain('class="cost">−111</span>');
    expect(html).toContain('28 agents on');
    expect(html).not.toContain('28 of 28');
    expect(html).toContain('<b>Model agrees</b> MIL +12.5');
    expect(html).not.toContain('Against: a signal');
    expect(html).toContain('teamlogos/nba/500/mil.png');
  });

  it('puts the matchup and ticket before the column and keeps the evidence once', () => {
    const html = renderStoryPage(story({}, { agents_in_market: 30, record_wins: 8, record_losses: 3, record_days: 15 }), web);
    const body = html.split('<body>')[1];
    expect(body).toContain('<figure class="broadcast"');
    expect(body).not.toContain('<figure class="cover"');
    expect(body.indexOf('class="broadcast"')).toBeLessThan(body.indexOf('class="ticket"'));
    expect(body.indexOf('class="ticket"')).toBeLessThan(body.indexOf('Long article paragraph.'));
    expect(body).toContain('28 of 30 on');
    expect(body).toContain('>+24</span>');
    expect(body).toContain('>73%</span>');
    expect(body).toContain('Record: 8-3.');
    expect(body).not.toContain('agents are on this pick');
    expect(body).not.toContain('The play');
    expect(body.match(/MIL \+12\.5/g)).toHaveLength(1);
    expect(body).toContain('8:10 PM ET');
    expect(body).not.toContain('Paycom Center');
  });

  it('never shows a locked matchup, even if a stale response still contains the pick', () => {
    const html = renderStoryPage(story({ picks_locked: true, picks: [pick] }), app);
    expect(html).not.toContain('story-art/');
    expect(html).not.toContain('mil.png');
    expect(html).not.toContain('12.5');
    expect(html).not.toContain('8:10 PM');
    expect(html).toContain('Unlock the pick');
  });

  it('never infers consensus from a fade or shows a guessed kickoff time', () => {
    const html = renderStoryPage(story({}, { agents_pick: 'OKC', start_time_known: false }, 'agent_fade'), web);
    expect(html).toContain('agents are on OKC');
    expect(html).not.toContain('class="agreement"');
    expect(html).not.toContain('8:10 PM');
  });

  it('keeps the player and the price on props, with the correct market and team', () => {
    const prop = { ...pick, market: 'prop', side: 'under', title: 'Derrick Henry Under 12.5 Rush Attempts (+101)',
      sport: 'nfl', price: 101, player: 'Derrick Henry', away: { name: 'Baltimore Ravens', abbr: 'BAL' },
      home: { name: 'Cincinnati Bengals', abbr: 'CIN' } };
    const html = renderStoryPage(story({}, { pick: prop, team: 'BAL', headshot_url: 'https://example.com/face.png' }, 'prop_streak'), web);
    expect(html).toContain('/story-art/football.webp');
    expect(html).toContain('class="portrait"><img src="https://example.com/face.png"');
    expect(html).toContain('>↓</span>');
    expect(html).toContain('Derrick Henry Under 12.5 Rush Attempts</strong>');
    expect(html.match(/\+101/g)).toHaveLength(1);
    expect(html).not.toContain('class="agreement"');
  });

  it('preserves a first-half pick without inventing a price or consensus on a stacked game', () => {
    const half = { ...pick, title: '1H Bucks Spread (+3.5)', period: 'h1', line: 3.5, price: null };
    const html = renderStoryPage(story({}, { pick: null, angles: [
      { situation: 'hot_signal', facts: { pick: half, signal_name: 'First half' } },
      { situation: 'agent_consensus', facts: { pick, agents_on_side: 9 } },
    ] }, 'stacked'), web);
    expect(html).toContain('>1H Bucks +3.5</strong>');
    expect(html).not.toContain('class="cost"');
    expect(html).not.toContain('class="agreement"');
    expect(html).toContain('agents are on this pick');
  });

  it('uses one cover on a multi-game story and retains the later plays', () => {
    const s = story();
    s.facts!.subjects!.push({ facts: { pick: { ...pick, market: 'total', title: 'Under 229.5' }, agents_on_side: 8 } });
    const html = renderStoryPage(s, web);
    expect(html.match(/class="broadcast"/g)).toHaveLength(1);
    expect(html.match(/class="ticket"/g)).toHaveLength(1);
    expect(html).toContain('Also in this story');
    expect(html).toContain('Under 229.5');
    expect(html).toContain('>8</span>');
  });

  it('keeps manual picks exactly once with or without matchup details', () => {
    const html = renderStoryPage(story({ situation: 'custom', picks: [pick, { title: 'Over 211.5' }], facts: { subjects: [] } }), web);
    expect(html.match(/Bucks \+12\.5/g)).toHaveLength(1);
    expect(html.match(/Over 211\.5/g)).toHaveLength(1);
    expect(html).not.toContain('class="agreement"');
  });

  it('escapes game, venue and pick text and never takes artwork paths from the feed', () => {
    const input = '"><img src=x onerror=alert(1)>';
    const html = renderStoryPage(story({}, { pick: { ...pick,
      home: { name: input, abbr: input, logo: 'https://evil.example/a.png' },
      venue: { name: input, location: input }, title: input,
    } }), app);
    expect(html).not.toContain(input);
    expect(html).toContain('&lt;img');
    expect(html).not.toContain('evil.example');
    expect(html).toContain('/story-art/basketball.webp');
  });

  it('renders the full blog post for every reader', () => {
    expect(renderStoryPage(story(), app).split('<body>')[1]).not.toContain('Short read.');
    expect(renderStoryPage(story(), app)).toContain('BlogPosting');
    const site = renderStoryPage(story(), web);
    expect(site).toContain('Long article paragraph.');
    expect(site).toContain('application/ld+json');
    expect(site).toContain('<link rel="canonical" href="https://wagerproof.bet/stories/x">');
  });

  it('keeps an unheaded column together without rendering an empty heading or excerpt', () => {
    const html = renderStoryPage(story({ blocks: [
      { type: 'read', paragraphs: ['Repeated excerpt'] },
      { type: 'article', sections: [{ heading: ' ', paragraphs: ['Opening.', 'Ending.'] }] },
    ] }), web).split('<body>')[1];
    expect(html).toContain('<section class="article"><p class="body">Opening.</p><p class="body">Ending.</p></section>');
    expect(html).not.toContain('Repeated excerpt');
  });

  it('shows a locked reader the teaser and nothing about the bet', () => {
    const html = renderStoryPage(story({ picks_locked: true, facts: null, blocks: [] }), web);
    expect(html).toContain('Something rare lined up tonight.');
    expect(html).toContain('Unlock the pick');
    expect(html).not.toContain('The play');
    expect(html).not.toContain('12.5');
  });

  it('leaves the play off an information-only story even though the facts carry one', () => {
    const html = renderStoryPage(story({ has_picks: false }), app);
    expect(html).not.toContain('The play');
    expect(html).not.toContain('class="ticket"');
    expect(html).toContain('class="broadcast"');
    expect(html).toContain('agents are on this pick');
  });

  it('draws one card per piece of matchup context, worded from the side being bet', () => {
    const html = renderStoryPage(story({}, {
      player: 'Bam Adebayo', opponent: 'DAL', position: 'C', market: 'player_rebounds', market_label: 'Rebounds',
      direction: 'under', line: 8.5, book_gap: { book: 'FanDuel', line: 9.5, price: -115, consensus_line: 8.5, books: 5 }, pieces: [
        { piece: 'vs_opponent', direction: 'under', hits: 4, games: 5, avg: 7 },
        { piece: 'position_allowed', direction: 'under', rank: 29, teams: 30, allowed: 9.8, league_avg: 11.2 },
        { piece: 'position_line', direction: 'under', hits: 16, games: 26 },
        { piece: 'scorer_rank_line', direction: 'under', hits: 15, games: 24, scorer_rank: 2 },
        { piece: 'rest', direction: 'under', hits: 6, games: 7, spot: '0' },
        { piece: 'flag', direction: 'under', wins: 10, losses: 12 },
      ] }, 'prop_context'), app);
    expect(html).toContain('MATCHUP EDGE');
    expect(html).toContain('>2nd</span><span class="txt">fewest rebounds allowed to centers in the league');
    expect(html).toContain('>16 of 26</span><span class="txt">centers went under their rebounds line against DAL this season');
    expect(html).toContain('second scorers went under their rebounds line against DAL');
    expect(html).toContain('on the second night of a back-to-back');
    expect(html).not.toContain('10-12');
    expect(html).toContain('>9.5</span><span class="txt">under 9.5 at FanDuel');
    expect(html).toContain('Most books have 8.5.');
    // The defense comes before his own history.
    expect(html.indexOf('fewest rebounds allowed')).toBeLessThan(html.indexOf('He averages 7 against them.'));
  });

  it('draws NBA last-10 bars from `value`, coloured against tonight\'s number, and does not repeat the pieces as reasons', () => {
    const s = story({}, { player: 'Paul George', market: 'player_assists', market_label: 'Assists', direction: 'over', line: 3.5,
      opponent: 'CHI', position: 'F', pieces: [{ piece: 'vs_opponent', direction: 'over', hits: 3, games: 4, avg: 4.8 }],
      recent_games: [{ opp: 'CHA', line: 4.5, value: 4 }, { opp: 'DET', line: 3.5, value: 3 }] }, 'prop_context');
    s.facts!.subjects![0].reasons = [{ kind: 'matchup', text: 'Agrees: over this line in 3 of 4 games vs CHI', agrees: true }];
    const html = renderStoryPage(s, app);
    expect(html).toContain('<span class="val ">4</span><span class="fill on"'); // 4 clears tonight's 3.5, not that night's 4.5
    expect(html).toContain('<span class="val miss">3</span>');
    expect(html).not.toContain('Over this line in 3 of 4 games vs CHI');
  });

  it('compares the current prop to the historical record without coloring bars by old lines', () => {
    const html = renderStoryPage(story({}, { direction: 'under', line: 12.5, hits_last10: 8,
      recent_games: [17, 17, 11, 17, 10, 13, 20, 15, 10, 17].map(actual => ({ actual, line: 19 })),
    }, 'prop_streak'), app);
    expect(html).toContain('>8 of 10</span><span class="txt">under the line posted for each game');
    expect(html).toContain('>3 of 10</span><span class="txt">under today’s line of 12.5');
    expect(html.match(/class="fill on"/g)).toHaveLength(3);
  });

  it('draws a college matchup edge: the combo record, why this team is in it, and a winning season record only', () => {
    const piece = (over: Record<string, unknown>) => ({ key: 'cold_vs_top25', team: 'New Haven', opp: 'Nebraska', hist_wins: 371, hist_losses: 270,
      hist_since: '2020-21', card_text: 'against the spread for teams that have been missing the number, when they face a KenPom top-25 opponent',
      season_wins: 36, season_losses: 26, detail: { ats_l5: -6.3, opp_kp_rank: 14 }, ...over });
    const html = renderStoryPage(story({}, { market: 'spread', bet_team: 'New Haven', pieces: [piece({}),
      piece({ key: 'skid_experienced', hist_wins: 523, hist_losses: 402, season_wins: 17, season_losses: 19, detail: { lose_streak: 4 } })] }, 'ncaab_matchup'), app);
    expect(html).toContain('MATCHUP EDGE');
    // Win percentage leads, the record sits under it, for the combo's history and its winning season.
    expect(html).toContain('<div class="num">58%</div><div class="cap">371-270 record</div>');
    expect(html).toContain('<div class="num">58%</div><div class="cap">36-26 record</div>');
    expect(html).toContain('New Haven have missed the spread by 6.3 points a game over their last 5. Nebraska are No. 14 in KenPom.');
    expect(html).toContain('New Haven have lost 4 straight.');
    expect(html).not.toContain('17-19');
  });

  it('draws a recap as one results list, with the record only on a winning day', () => {
    const sub = (title: string, result: string, final: string | null, record: Record<string, number>) =>
      ({ label: title, sport: 'nba', facts: { graded_pick: { title }, result, final_text: final, record } });
    const page = (record: Record<string, number>) => renderStoryPage({ ...story({ has_picks: false, picks: [] }, {}, 'recap'),
      facts: { situation: 'recap', subjects: [sub('Warriors Spread (+1.5)', 'win', 'HOU 105, GSW 106', record),
        sub('Under 219.5', 'loss', 'DEN 120, MIN 110', record), sub('Heat Moneyline (+120)', 'pending', null, record)] } }, app);
    const winningDay = page({ wins: 3, losses: 1, pushes: 0, pending: 1 });
    expect(winningDay).toContain('RESULTS');
    expect(winningDay).not.toContain('class="broadcast"');
    expect(winningDay).toContain('>3-1</span>');
    expect(winningDay).toContain('Warriors Spread (+1.5)<div class="sub">HOU 105, GSW 106</div>');
    expect(winningDay).toContain('>Lost</span>');
    expect(winningDay).toContain('>Not final</span>');
    expect(winningDay).not.toContain('The play');
    const losingDay = page({ wins: 1, losses: 3, pushes: 0, pending: 0 });
    expect(losingDay).not.toContain('The record');
    expect(losingDay).toContain('How every pick finished');
  });

  it('signs the byline with the WagerProof shield, not a letter', () => {
    const html = renderStoryPage(story(), app);
    expect(html).toContain('<span class="seal" aria-hidden="true"><img src="data:image/png;base64,');
    expect(html).not.toContain('aria-hidden="true">W</span>');
  });

  it('draws a college logo from the pick, and refuses an image from anywhere else', () => {
    const espn = 'https://a.espncdn.com/i/teamlogos/ncaa/500/2250.png';
    expect(logoUrl('ncaab', { name: 'Gonzaga', abbr: null, logo: espn })).toBe(espn);
    expect(logoUrl('ncaab', { name: 'Gonzaga', abbr: null, logo: 'https://evil.example/x.png' })).toBeNull();
    expect(logoUrl('ncaab', { name: 'Gonzaga', abbr: null })).toBeNull();
  });

  it('names a college matchup by school codes in the matchup row and in full on the cover', () => {
    const college = { sport: 'ncaab', market: 'moneyline', side: 'home', title: 'Kennesaw State Moneyline (-140)',
      away: { name: 'Western Kentucky', abbr: 'WKU' }, home: { name: 'Kennesaw State', abbr: 'KENN' } };
    const html = renderStoryPage(story({}, { pick: college }), app);
    expect(html).toContain('WKU @ KENN · NCAAB');
    expect(html).toContain('<strong>Western Kentucky</strong>');
    expect(html).toContain('<strong>Kennesaw State</strong>');
    expect(html).toContain('class="monogram">KENN');
    expect(html).toContain('class="cost">−140');
  });

  it('keeps one signal in one card and headlines a long record with its win rate', () => {
    const html = renderStoryPage(story({}, { signal_name: 'New Coach', one_liner: 'Back it.', trigger: 'Fires here.',
      season_wins: 53, season_losses: 35, last10: 'WLLWWLLWWW', backtest_wins: 1668, backtest_losses: 1341 }, 'hot_signal'), app);
    const cardHtml = html.split('<section class="card">').find((c) => c.includes('New Coach')) ?? '';
    // Name, why, season record and past record all sit in the same card.
    // Name, both records and the reason it fires here all sit in the same card.
    expect(cardHtml.split('<div class="part">').length - 1).toBe(3);
    expect(cardHtml).toContain('<div class="num">60%</div><div class="cap">53-35 record</div>');
    expect(cardHtml).toContain('<div class="num">55%</div><div class="cap">1,668-1,341 record</div>');
    expect(cardHtml).toContain('Why it fires in this game');
    expect(cardHtml).toContain('Fires here.');
  });

  it('draws a signal once and lists every play that matches it', () => {
    const sig = { signal_name: 'New Coach', one_liner: 'Back it.', season_wins: 53, season_losses: 35, backtest_wins: 1668, backtest_losses: 1341 };
    const play = (away: string, home: string, title: string, trigger: string) => ({ label: title, sport: 'ncaab', game: `${away} @ ${home}`,
      facts: { ...sig, trigger, pick: { sport: 'ncaab', market: 'spread', title, away: { name: away, abbr: away.slice(0, 3).toUpperCase() }, home: { name: home, abbr: home.slice(0, 3).toUpperCase() } } } });
    const base = story({}, {}, 'hot_signal');
    const html = renderStoryPage({ ...base, facts: { situation: 'hot_signal', subjects: [
      play('Monmouth', 'Stony Brook', 'Monmouth Spread (+3.5)', 'Fires for Monmouth.'),
      play('Cornell', 'Gonzaga', 'Cornell Spread (+18.5)', 'Fires for Cornell.'),
      play('Rider', 'Siena', 'Rider Spread (+9.5)', 'Fires for Rider.')] } }, app);
    // One definition and one pair of records for three plays.
    expect(html.split('>New Coach</div>').length - 1).toBe(1);
    expect(html.split('1,668-1,341 record').length - 1).toBe(1);
    expect(html).toContain('3 plays that match');
    for (const text of ['Cornell Spread (+18.5)', 'Fires for Cornell.', 'Rider Spread (+9.5)', 'Fires for Rider.', 'Fires for Monmouth.']) expect(html).toContain(text);
    // Plays backed only by the signal are listed under it, not repeated as cards of their own.
    expect(html).not.toContain('Also in this story');
  });

  it('puts every pick above the article and shows each bet on a game with several signals', () => {
    const pick = (title: string, market: string) => ({ sport: 'ncaab', market, title, away: { name: 'Kansas State', abbr: 'KSU' }, home: { name: 'Baylor', abbr: 'BAY' } });
    const stacked = { label: 'Kansas State @ Baylor', sport: 'ncaab', game: 'Kansas State @ Baylor', facts: { angles: [
      { situation: 'agents_model', facts: { agents_on_side: 5, pick: pick('1H Baylor Spread (-7.5)', 'spread') } },
      { situation: 'agent_consensus', facts: { agents_on_side: 9, pick: pick('1H Baylor Spread (-7.5)', 'spread') } },
      { situation: 'agent_consensus', facts: { agents_on_side: 7, pick: pick('Over 151.5', 'total') } }] } };
    const base = story({}, {}, 'stacked');
    const html = renderStoryPage({ ...base, blocks: [{ type: 'read', paragraphs: ['Long article paragraph.'] }],
      facts: { situation: 'stacked', subjects: [stacked] } }, app);
    const body = html.split('<body>')[1];
    // Both bets, each once, before the first word of the article.
    const top = body.slice(0, body.indexOf('Long article paragraph.'));
    // The lead bet is on the ticket; the game's other bet is listed right under it.
    expect(top).toContain('class="ticket"');
    expect(top).toContain('One more pick in this story');
    expect(top.split('Over 151.5').length - 1).toBe(1);
    // The hidden-pick case shows no bet anywhere on the page.
    const hidden = renderStoryPage({ ...base, has_picks: false, facts: { situation: 'stacked', subjects: [stacked] } }, app);
    expect(hidden.split('<body>')[1]).not.toContain('Over 151.5');
  });

  it('never shows a losing or flat record', () => {
    const losing = renderStoryPage(story({}, { record_wins: 4, record_losses: 9, record_days: 30 }), app);
    expect(losing).not.toContain('4-9');
    const flat = renderStoryPage(story({}, { season_wins: 5, season_losses: 5, signal_name: 'S', backtest_wins: 1049, backtest_losses: 871 }, 'hot_signal'), app);
    expect(flat).not.toContain('5-5');
    expect(flat).toContain('1,049-871');
  });

  it('reads an over/under spot record from the side being bet', () => {
    const html = renderStoryPage(story({}, { kind: 'ou', spot: 'is_after_loss', direction: 'under', record: '4-12-0', team: 'Golden State' }, 'team_spot'), app);
    expect(html).toContain('>75%</span><span class="txt">win rate to the under after a loss');
    expect(html).toContain('Record: 12-4.');
  });

  it('does not call a moneyline price change a move in points', () => {
    const ml = renderStoryPage(story({}, { market: 'ml', move: -40, money_pct_on_money_side: 96, money_side: 'Ohio', public_side: 'ND State' }, 'sharp_split'), app);
    expect(ml).toContain('96%');
    expect(ml).not.toContain('40 points');
    const spread = renderStoryPage(story({}, { market: 'spread', move: -1, money_pct_on_money_side: 82, money_side: 'Denver' }, 'sharp_split'), app);
    expect(spread).toContain('1 point</span>');
  });

  it('escapes text that came from a person or a feed', () => {
    const html = renderStoryPage(story({ title: '<script>alert(1)</script>' }), app);
    expect(html).not.toContain('<script>alert(1)</script>');
    expect(html).toContain('&lt;script&gt;');
  });

  it('falls back to initials for a school with no logo, and still renders an unknown trigger', () => {
    expect(logoUrl('ncaab', { name: 'UTSA', abbr: null })).toBeNull();
    expect(logoUrl('nba', { name: 'Utah Jazz', abbr: 'UTA' })).toContain('/utah.png');
    expect(renderStoryPage(story({}, {}, 'something_new'), app)).toContain('Every agent is on the Bucks');
  });

  it('parses records and renders the not-found page', () => {
    expect(parseRecord('1,049-871 (54.6%) backing road dogs')).toEqual([1049, 871]);
    expect(parseRecord('n/a')).toBeNull();
    expect(renderStoryNotFound()).toContain('noindex');
  });

  it('shows the pick of a story the owner wrote himself, and nothing when there is none', () => {
    const own = { id: 'x', situation: 'custom', title: 'Why Boston is different at home', has_picks: true, picks_locked: false,
      picks: [{ title: 'Celtics Moneyline (-250)' }], facts: { situation: 'custom', subjects: [] },
      blocks: [{ type: 'read', paragraphs: ['First paragraph.', 'Second paragraph.'] }] };
    const html = renderStoryPage(own as never, { url: 'https://wagerproof.bet/stories/x' });
    expect(html).toContain('Celtics Moneyline (-250)');
    expect(html).toContain('Second paragraph.');
    const info = renderStoryPage({ ...own, has_picks: false, picks: [] } as never, { url: 'u' });
    expect(info).not.toContain('The play');
    const locked = renderStoryPage({ ...own, picks_locked: true, picks: [], blocks: [], facts: null, teaser: 'Inside.' } as never, { url: 'u' });
    expect(locked).not.toContain('Celtics');
  });
});
