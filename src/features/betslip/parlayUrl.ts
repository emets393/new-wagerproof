import type { BetslipLinkRow, LaunchBook } from './types';
import { isLaunchBook } from './types';

export interface ParlayLegLink {
  bookmaker_key: string;
  sid: string;
  link: string;
}

function encodeSid(sid: string): string {
  return encodeURIComponent(sid);
}

function fanDuelMarketId(link: string): string | null {
  try {
    return new URL(link).searchParams.get('marketId');
  } catch {
    return null;
  }
}

function fanaticsLegs(link: string): Array<Record<string, string>> | null {
  try {
    const raw = new URL(link).searchParams.get('deep_link_sub1');
    if (!raw) return null;
    const parsed = JSON.parse(raw) as { legs?: Array<Record<string, string>> };
    return Array.isArray(parsed.legs) ? parsed.legs : null;
  } catch {
    return null;
  }
}

/** Single legs always use the stored link. Construct a URL only for 2+ legs. */
export function betslipUrl(book: string, legs: ParlayLegLink[]): string | null {
  if (!isLaunchBook(book) || legs.length === 0) return null;
  if (legs.some((leg) => leg.bookmaker_key !== book || !leg.sid || !leg.link || leg.link.includes('{'))) {
    return null;
  }
  if (legs.length === 1) return legs[0].link;

  if (book === 'draftkings') {
    return `https://sportsbook.draftkings.com/?outcomes=${legs.map((leg) => encodeSid(leg.sid)).join(',')}`;
  }

  if (book === 'fanduel') {
    const marketIds = legs.map((leg) => fanDuelMarketId(leg.link));
    if (marketIds.some((id) => !id) || marketIds.length !== legs.length) return null;
    return (
      'https://sportsbook.fanduel.com/addToBetslip'
      + `?marketIds=${marketIds.map((id) => encodeURIComponent(id as string)).join(',')}`
      + `&selectionIds=${legs.map((leg) => encodeSid(leg.sid)).join(',')}`
    );
  }

  if (book === 'williamhill_us') {
    return `https://sportsbook.caesars.com/betslip?selectionIds=${legs.map((leg) => encodeSid(leg.sid)).join(',')}&dl=betslip`;
  }

  const combined: Array<Record<string, string>> = [];
  for (const leg of legs) {
    const parsed = fanaticsLegs(leg.link);
    if (!parsed || parsed.length === 0) return null;
    combined.push(...parsed);
  }
  const first = new URL(legs[0].link);
  first.searchParams.set('deep_link_sub1', JSON.stringify({ legs: combined }));
  return first.toString();
}

export function fallbackUrl(legs: Array<Pick<BetslipLinkRow, 'link' | 'event_link'>>): string | null {
  const event = legs.find((leg) => leg.event_link && !leg.event_link.includes('{'))?.event_link;
  return event || null;
}

export function booksForLegs(legsByBook: Map<string, ParlayLegLink[]>, legCount: number): LaunchBook[] {
  return (['draftkings', 'fanduel', 'williamhill_us', 'fanatics'] as LaunchBook[]).filter((book) => {
    const legs = legsByBook.get(book) || [];
    return legs.length === legCount && betslipUrl(book, legs) != null;
  });
}
