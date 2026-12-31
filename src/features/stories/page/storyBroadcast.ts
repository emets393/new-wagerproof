import { getNflLinesCity } from '../../../utils/nflTeamAssets';
import { getCFBTeamColors, getNBATeamColors, getNCAABTeamColors, getNFLTeamColors } from '../../../utils/teamColors';
import { canonicalNbaName } from '../../publicBetting/api/nbaNames';
import type { StoryPick, StorySubject, StoryTeam } from './renderStoryPage';
import { esc, initials, logoUrl, MARKET_LABEL, num, shortName } from './storyFormat';
import { STORY_LOGO } from './storyLogo';

// The artwork is illustrative. Only print a venue/location if it came with the game:
// a "home" team can be playing at a neutral site.
function backdrop(sport: string, pick: StoryPick) {
  if (sport === 'NFL' || sport === 'CFB') return 'football';
  if (sport === 'NBA' && pick.home?.abbr === 'OKC' && (!pick.venue || pick.venue.name === 'Paycom Center')) return 'okc';
  return 'basketball';
}

function teamDisplay(sport: string, team: StoryTeam, side: 'away' | 'home') {
  const name = (team.name || team.abbr || '').trim();
  const canonical = sport === 'NBA' ? canonicalNbaName(name) : name;
  const full = typeof canonical === 'string' ? canonical : name;
  const title = shortName(sport, { name: full });
  const city = full.slice(0, full.length - title.length).trim();
  const colors = sport === 'NBA' ? getNBATeamColors(full)
    : sport === 'NFL' ? getNFLTeamColors(getNflLinesCity(team.abbr || full) ?? city)
    : sport === 'CFB' ? getCFBTeamColors(full) : getNCAABTeamColors(full);
  // The league palettes share a grey sentinel for unmapped schools.
  const palette = !colors.primary || colors.primary === '#6B7280'
    ? side === 'away' ? { primary: '#07604c', secondary: '#90eed8' } : { primary: '#124982', secondary: '#89c9fd' }
    : colors;
  const code = team.abbr?.length && team.abbr.length <= 4 ? team.abbr : initials(full);
  const url = logoUrl(sport, team);
  const mark = url ? `<img src="${esc(url)}" alt="">` : `<span class="monogram">${esc(code)}</span>`;
  const size = title.length > 16 ? 'long' : title.length > 7 ? 'medium' : 'short';
  return {
    full, code: team.abbr || title,
    color: `--${side}:${palette.primary};--${side}-accent:${palette.secondary}`,
    team: `<div class="side ${side} ${size}">${mark}<span>${esc(city)}</span><strong>${esc(title)}</strong></div>`,
    badge: `<span class="${side}">${mark}</span>`,
  };
}

// Compact the pipeline's canonical spread label. Preserve edited titles, first-half
// bets and lines exactly. A quoted price belongs to the pick, never to a default.
function selection(pick: StoryPick) {
  let title = pick.title?.trim() ?? '';
  let price = num(pick.price);
  const quoted = title.match(/\s+\(([+−-]?\d{3,})\)$/);
  if (quoted && !title.slice(0, quoted.index).endsWith(' Spread')) {
    price = Number(quoted[1].replace('−', '-'));
    title = title.slice(0, quoted.index);
  }
  if (pick.market === 'spread') title = title.replace(/ Spread \(([+-]?\d+(?:\.\d+)?|PK)\)$/, ' $1');
  if (pick.period === 'h1' && !/^(1H|first half)\b/i.test(title)) title = '1H ' + title;
  const odds = !price ? '' : `<span class="cost">${price > 0 ? '+' : '−'}${Math.abs(price)}</span>`;
  return { title, odds };
}

const AGENTS = [
  ['#6366f1', '<path d="M8 48a42 42 0 0 1 84 0v26a18 18 0 0 1-18 18H26A18 18 0 0 1 8 74Z"/>'],
  ['#f97316', '<rect x="10" y="10" width="80" height="80" rx="17"/>'],
  ['#ec4899', '<circle cx="50" cy="50" r="48"/>'],
  ['#0da991', '<circle cx="32" cy="57" r="31"/><circle cx="68" cy="57" r="31"/><circle cx="50" cy="32" r="31"/>'],
].map(([color, shape]) => `<svg viewBox="0 0 100 100"><g transform="rotate(-18 50 50)" fill="${color}">${shape}<rect x="43" y="30" width="11" height="24" rx="5" fill="white"/><rect x="67" y="30" width="10" height="24" rx="5" fill="white"/></g></svg>`);

function consensus(subject: StorySubject, title: string) {
  const count = num(subject.facts?.agents_on_side);
  const total = num(subject.facts?.agents_in_market);
  if (!count || count < 1 || !Number.isInteger(count)) return '';
  const statement = total && Number.isInteger(total) && total >= count ? `${count} of ${total}` : `${count} agent${count === 1 ? '' : 's'}`;
  const extra = count > AGENTS.length ? `<span>+${count - AGENTS.length}</span>` : '';
  return `<div class="agreement"><span class="agents" aria-hidden="true">${AGENTS.slice(0, count).join('')}${extra}</span>
    <span class="claim">${statement} on <strong>${esc(title)}</strong></span><span class="flag">Consensus</span></div>`;
}

const pin = '<svg viewBox="0 0 16 20" aria-hidden="true"><path fill-rule="evenodd" d="M8 20S0 11.7 0 8a8 8 0 1 1 16 0c0 4-8 12-8 12M8 5a3 3 0 1 0 0 6 3 3 0 0 0 0-6"/></svg>';
function marketMark(pick: StoryPick) {
  const market = pick.market || '';
  if (!Object.prototype.hasOwnProperty.call(MARKET_LABEL, market)) return '';
  let mark = 'O/U', tone = '';
  if (market === 'spread') mark = '±';
  else if (market === 'moneyline') { mark = 'ML'; tone = 'purple'; }
  else if (pick.prop_market === 'player_anytime_td') mark = 'TD';
  else if (pick.side === 'over') { mark = '↑'; tone = 'green'; }
  else if (pick.side === 'under') { mark = '↓'; tone = 'amber'; }
  return `<span class="market ${tone}" aria-label="${esc(MARKET_LABEL[market])}">${mark}</span>`;
}

type DisplayTeam = ReturnType<typeof teamDisplay>;

function avatars(pick: StoryPick, subject: StorySubject | undefined, away: DisplayTeam, home: DisplayTeam) {
  if (pick.market !== 'prop' || !pick.player) return away.badge + home.badge;
  const photo = subject?.facts?.headshot_url;
  const face = typeof photo === 'string' && photo.startsWith('https://')
    ? `<img src="${esc(photo)}" alt="">`
    : `<b>${esc(initials(pick.player))}</b>`;
  const team = subject?.facts?.team;
  const badge = [away, home].find(t => team && (t.code === team || t.full === team))?.badge ?? '';
  return `<span class="portrait">${face}</span>${badge}`;
}

interface BroadcastInput {
  pick: StoryPick;
  subject?: StorySubject;
  sport: string;
  situation: string;
  startsAt?: string | null;
  showPlay: boolean;
}

export function renderBroadcast({ pick, subject, sport, situation, startsAt, showPlay }: BroadcastInput) {
  if (!(pick.away?.name || pick.away?.abbr) || !(pick.home?.name || pick.home?.abbr)) return null;
  const away = teamDisplay(sport, pick.away, 'away');
  const home = teamDisplay(sport, pick.home, 'home');
  const date = startsAt ? new Date(startsAt) : null;
  const et = { timeZone: 'America/New_York' };
  const valid = date && Number.isFinite(date.getTime());
  const time = valid ? date.toLocaleTimeString('en-US', { ...et, hour: 'numeric', minute: '2-digit' }) + ' ET' : '';
  const day = valid ? date.toLocaleDateString('en-US', { ...et, weekday: 'short', month: 'short', day: 'numeric' }) : '';
  const location = pick.venue?.location;
  const label = [sport, away.code + ' @ ' + home.code].filter(Boolean).join(' · ');
  const footer = [pick.venue?.name || day, time].filter(Boolean).map(esc).join('<i></i>');
  const theme = `${away.color};${home.color}`;
  const cover = `<figure class="broadcast" style="${theme}" aria-label="${esc(away.full)} at ${esc(home.full)}">
    <img class="venue" alt="" src="/story-art/${backdrop(sport, pick)}.webp" fetchpriority="high">
    <div class="split"></div>${away.team}${home.team}
    <div class="divider"></div><div class="at-tag"><span>AT</span></div>
    <div class="network"><img src="${STORY_LOGO}" alt="">Wager<span>Proof™</span></div>
    <div class="place">${location ? pin + esc(location) : esc(label)}</div>
    ${footer ? `<div class="baseline">${footer}</div>` : ''}
  </figure>`;
  if (!showPlay || !pick.title?.trim()) return { html: cover, ticket: false, hasConsensus: false };

  const { title, odds } = selection(pick);
  const market = pick.market || '';
  const matchup = `${away.code} @ ${home.code}`;
  const details = [matchup, sport, time].filter(Boolean).map(esc).join(' · ');
  const model = subject?.reasons?.find(r => r.kind === 'model' && r.agrees && r.text);
  const evidence = model?.text?.replace(/^Agrees:\s*/i, '').replace(/^our model \((.*)\)$/i, '$1');
  const reason = evidence ? `<div class="reason"><b>Model agrees</b> ${esc(evidence)}</div>` : '';
  // A fade can have an agent count for the opposite side. Stacked angles can
  // describe different picks. Never infer agreement from a count alone.
  const strip = subject && situation === 'agent_consensus' ? consensus(subject, title) : '';
  const ticket = `<section class="ticket" aria-label="${esc(MARKET_LABEL[market] || 'Game')} pick" style="${theme}">
    <div class="home-row"><div class="pair" aria-hidden="true">${avatars(pick, subject, away, home)}</div>
      <div class="selection"><div class="pick-line">${marketMark(pick)}<strong>${esc(title)}</strong>${odds}</div>
        <div class="details">${details}</div>${reason}</div></div>${strip}</section>`;
  return { html: cover + ticket, ticket: true, hasConsensus: !!strip, model };
}
