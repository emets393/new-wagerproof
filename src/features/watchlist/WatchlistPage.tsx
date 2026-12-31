import { useMemo, useState } from 'react';
import { ArrowUpRight, Check, ChevronDown, ChevronLeft, Copy, MoreHorizontal, RefreshCw, Share, Trash2, Zap } from 'lucide-react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { toast } from 'sonner';
import { useQuery } from '@tanstack/react-query';
import { useIsDesktopSplit } from '@/components/layout/SplitViewLayout';
import { MarketMark, marketKind } from '@/components/surface/MarketMark';
import { Sheet } from '@/components/surface/Sheet';
import '@/components/surface/surface.css';
import { TeamPair } from '@/components/surface/TeamPair';
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from '@/components/ui/dropdown-menu';
import { useAuth } from '@/contexts/AuthContext';
import { openBetslip } from '@/features/betslip/openBetslip';
import { fallbackUrl } from '@/features/betslip/parlayUrl';
import { BOOK_TITLES, type LaunchBook } from '@/features/betslip/types';
import { shortTitle, whenLabel } from '@/features/picks/format';
import { SPORT_LABELS } from '@/features/games/types';
import { formatLine, formatOdds, gameKey, groupByGame, matchupLabel, type SavedPick } from './bet';
import { BookBar, BookLogo } from './BookBar';
import type { BookReview, ReviewLeg } from './bookReview';
import { americanOdds, chanceText, DEFAULT_WAGER, estimate, money, WAGER_STOPS } from './estimate';
import { fetchFinals } from './fetchFinals';
import { gradePick, gradeText } from './grade';
import { ticketLegs, ticketNote } from './ticket';
import { UndoButton } from './UndoButton';
import { useBookReviews } from './useBookReviews';
import { useWatchlist, type Watchlist } from './useWatchlist';

const meta = (pick: SavedPick) => `${matchupLabel(pick)} · ${SPORT_LABELS[pick.sport]} · ${whenLabel(pick)}${pick.ticket && !pick.startsAt ? ' · Time TBD' : ''}`;

function RemoveButton({ pick, watchlist }: { pick: SavedPick; watchlist: Watchlist }) {
  return (
    <button type="button" className="wps-plain" aria-label={`Remove ${shortTitle(pick)}`} onClick={() => watchlist.remove(pick)}><Trash2 size={16} /></button>
  );
}

/** The legs of a saved same-game parlay, each at the price it was saved at. */
function TicketLegs({ pick, grade }: { pick: SavedPick; grade?: (leg: SavedPick) => string }) {
  return (
    <ul className="wps-legs">
      {ticketLegs(pick).map((leg) => (
        <li key={leg.id}>
          <MarketMark kind={marketKind(leg.market, leg.side)} />
          <span>{shortTitle(leg)}{grade && <small className="wps-dim"> · {grade(leg)}</small>}</span>
          <span className="wps-num">{formatOdds(leg.price)}</span>
        </li>
      ))}
    </ul>
  );
}

/** One saved ticket. It has no tick, because it never joins the estimate or a sportsbook slip. */
function TicketRow({ pick, watchlist, joined }: { pick: SavedPick; watchlist: Watchlist; joined: boolean }) {
  return (
    <div className={joined ? 'wps-saved is-ticket is-joined' : 'wps-saved is-ticket'}>
      <TeamPair teams={pick} scale={0.88} />
      <span style={{ minWidth: 0 }}>
        <Link className="wps-title no-underline" to={`/games?sport=${pick.sport}&game=${encodeURIComponent(pick.gameId)}`} title="Open game"><span>{pick.title}</span></Link>
        <span className="wps-meta">{meta(pick)}</span>
      </span>
      <RemoveButton pick={pick} watchlist={watchlist} />
      <TicketLegs pick={pick} />
      <p className="wps-dim" style={{ fontSize: 12 }}>{ticketNote(pick.ticket!)}</p>
    </div>
  );
}

function SavedRow({ pick, watchlist, review, joined }: { pick: SavedPick; watchlist: Watchlist; review: BookReview | null; joined: boolean }) {
  const counted = !pick.excluded;
  const leg = review?.legs.find((row) => row.pick.id === pick.id);
  const now = leg?.status === 'changed'
    ? leg.row?.point == null ? null : pick.side === 'over' || pick.side === 'under' ? String(leg.row.point) : formatLine(Number(leg.row.point))
    : leg?.priceMoved ? formatOdds(leg.row?.price) : null;
  return (
    <div className={joined ? 'wps-saved is-joined' : 'wps-saved'} style={counted ? undefined : { opacity: 0.6 }}>
      <button
        type="button"
        role="checkbox"
        aria-checked={counted}
        aria-label={`Count ${shortTitle(pick)}`}
        className="wps-tick"
        style={counted ? undefined : { background: 'none', boxShadow: 'inset 0 0 0 1.5px var(--wps-line-strong)' }}
        onClick={() => watchlist.setExcluded(pick.id, counted)}
      >
        {counted && <Check size={15} strokeWidth={3} />}
      </button>
      <TeamPair teams={pick} scale={0.88} />
      <span style={{ minWidth: 0 }}>
        <Link className="wps-title no-underline" to={`/picks?pick=${encodeURIComponent(pick.id)}`} title="Open research">
          <MarketMark kind={marketKind(pick.market, pick.side)} />
          <span>{shortTitle(pick)}</span>
        </Link>
        <span className="wps-meta">{meta(pick)}</span>
        {now && review && <span className="wps-chip" style={{ marginTop: 5 }}><BookLogo book={review.book} size={12} />Now {now}</span>}
        {counted && pick.price === null && <span className="wps-meta wps-amber">Price pending</span>}
        {leg?.status === 'omitted' && review && <span className="wps-meta wps-amber">{leg.reason === 'Game started' ? leg.reason : `No link at ${BOOK_TITLES[review.book]}`}</span>}
      </span>
      <span className="wps-cluster" style={{ gap: 2 }}>
        <span className="wps-odds">{formatOdds(pick.price) ?? '—'}</span>
        <RemoveButton pick={pick} watchlist={watchlist} />
      </span>
    </div>
  );
}

function savedWager(): number {
  try {
    const value = Number(window.localStorage.getItem('wagerproof:watchlist:wager'));
    return WAGER_STOPS.includes(value) ? value : DEFAULT_WAGER;
  } catch {
    return DEFAULT_WAGER;
  }
}

type Books = ReturnType<typeof useBookReviews>;

function availability(review: BookReview, total: number, loading: boolean): string {
  if (loading) return 'Checking availability…';
  if (review.available === 0) return 'None of your picks right now';
  if (review.omissions) return `${review.available} of ${total} picks will open`;
  const [first] = review.legs;
  if (total === 1 && first.row) return `1 of 1 available · ${[first.row.point == null || first.pick.market === 'h2h' ? null : first.row.point, formatOdds(first.row.price)].filter((part) => part != null).join(' ')}`;
  return `${total} of ${total} ${total === 1 ? 'pick' : 'picks'} available`;
}

const atBook = ({ pick, row }: ReviewLeg) => shortTitle({ ...pick, line: row?.point == null ? null : Number(row.point), title: `${pick.side === 'under' ? 'Under' : 'Over'} ${row?.point ?? ''}` });

/** Asked before a book opens with fewer picks or different numbers than the ones saved. */
function ConfirmOpen({ review, total, onClose }: { review: BookReview; total: number; onClose: () => void }) {
  const title = BOOK_TITLES[review.book];
  const moved = review.legs.filter((leg) => leg.status === 'changed' || leg.priceMoved);
  const missing = review.legs.filter((leg) => leg.status === 'omitted');
  const rows = review.legs.flatMap((leg) => (leg.row ? [leg.row] : []));
  return (
    <Sheet open onOpenChange={(open) => !open && onClose()} title={missing.length ? 'Open fewer picks?' : 'Open with new numbers?'} done="Cancel">
      {missing.length > 0 && <p style={{ padding: '6px 16px 0' }}>Only {review.available} of {total} picks will open.</p>}
      {missing.length > 0 && (
        <>
          <h3 className="wps-inset-head">Left out</h3>
          <div className="wps-inset">{missing.map((leg) => <div key={leg.pick.id} className="wps-line"><span>{shortTitle(leg.pick)}</span><span className="wps-dim wps-small">{leg.reason}</span></div>)}</div>
        </>
      )}
      {moved.length > 0 && (
        <>
          <h3 className="wps-inset-head">Different from what you saved</h3>
          <div className="wps-inset">
            {moved.map((leg) => (
              <div key={leg.pick.id} className="wps-line">
                <span>{shortTitle(leg.pick)} {formatOdds(leg.pick.price)}</span>
                <span className="wps-amber">Now {leg.status === 'changed' ? `${atBook(leg)} ` : ''}{formatOdds(leg.row?.price)}</span>
              </div>
            ))}
          </div>
        </>
      )}
      <button type="button" className="wps-btn is-green is-wide" style={{ marginTop: 18 }} onClick={() => { openBetslip(review.url!, fallbackUrl(rows)); onClose(); }}>
        Open {review.available} at {title} <ArrowUpRight size={18} aria-hidden />
      </button>
    </Sheet>
  );
}

/** Estimate and sportsbooks for the ticked picks. Sits beside the list on a desktop, under it on a phone. */
function Slip({ picks, books, review, onBook, showAll }: { picks: SavedPick[]; books: Books; review: BookReview; onBook: (book: LaunchBook) => void; showAll: boolean }) {
  const [wager, setWager] = useState(savedWager);
  const [open, setOpen] = useState(showAll);
  const [confirming, setConfirming] = useState(false);
  const { count, sameGame, decimal } = estimate(picks);
  const title = BOOK_TITLES[review.book];
  const listed = open || showAll;
  if (count === 0) {
    return <div className="wps-inset"><div><p className="wps-h3">No picks counted</p><p className="wps-dim" style={{ marginTop: 4 }}>Tick a pick to add it.</p></div></div>;
  }
  const launch = () => {
    if (review.changes + review.omissions > 0) setConfirming(true);
    else openBetslip(review.url!, fallbackUrl(review.legs.flatMap((leg) => (leg.row ? [leg.row] : []))));
  };
  const separate = !books.loading && !review.url && review.available > 0;
  return (
    <div className="wps-inset wps-slip">
      <div>
        {decimal ? (
          <>
            <div className="wps-line" style={{ alignItems: 'flex-end' }}>
              <div>
                <p className="wps-dim" style={{ fontSize: 12 }}>{count === 1 ? 'If it wins' : count === 2 ? 'If both win' : `If all ${count} win`}</p>
                <p className="wps-num" style={{ fontSize: 21, fontWeight: 700 }}>{money(wager)} to win {money(Math.round(wager * (decimal - 1) * 100) / 100)}</p>
              </div>
              <div style={{ textAlign: 'right' }}>
                <p className="wps-dim" style={{ fontSize: 12 }}>{count === 1 ? 'Odds' : 'Est. combined odds'}</p>
                <p className="wps-green wps-num" style={{ fontSize: 27, fontWeight: 700, lineHeight: 1.1 }}>{americanOdds(decimal)}</p>
              </div>
            </div>
            <div className="wps-line wps-dim wps-small" style={{ marginTop: 14, fontWeight: 500 }}><span>Wager</span><span>{chanceText(decimal)} implied chance</span></div>
            <input
              className="wps-range"
              type="range"
              aria-label="Wager"
              aria-valuetext={money(wager)}
              min={0}
              max={WAGER_STOPS.length - 1}
              value={WAGER_STOPS.indexOf(wager)}
              onChange={(event) => {
                const next = WAGER_STOPS[Number(event.target.value)];
                setWager(next);
                try { window.localStorage.setItem('wagerproof:watchlist:wager', String(next)); } catch { /* the slider still works for this visit */ }
              }}
            />
          </>
        ) : (
          <>
            <p className="wps-h3">{sameGame ? 'Same-game parlay' : 'Price at sportsbook'}</p>
            <p className="wps-dim" style={{ marginTop: 4 }}>The sportsbook confirms which picks can be combined and sets the final odds.</p>
          </>
        )}
        <div className="wps-books">
          <BookBar book={review.book}>
            <button type="button" disabled={books.loading || !review.url} onClick={launch}>
              <BookLogo book={review.book} />
              <span style={{ flex: 1 }}><strong>{books.loading || review.url ? `Open in ${title}` : separate ? `${title} opens these one at a time` : `${title} unavailable`}</strong><small>{availability(review, count, books.loading)}</small></span>
              {review.url && <ArrowUpRight size={18} aria-hidden />}
            </button>
            {!showAll && (
              <button type="button" style={{ flex: 'none' }} aria-expanded={listed} aria-label={listed ? 'Hide sportsbooks' : 'Change sportsbook'} onClick={() => setOpen(!open)}>
                <ChevronDown size={18} style={{ transform: listed ? 'rotate(180deg)' : undefined }} />
              </button>
            )}
          </BookBar>
          {separate && review.legs.map((leg) => leg.row && (
            <button key={leg.pick.id} type="button" className="wps-btn" onClick={() => openBetslip(leg.row!.link, leg.row!.event_link)}>
              {atBook(leg)} {formatOdds(leg.row.price)} <ArrowUpRight size={16} aria-hidden />
            </button>
          ))}
          {listed && !books.loading && (
            <div role="radiogroup" aria-label="Sportsbook" className="wps-books">
              {books.reviews.map((item) => (
                <BookBar key={item.book} book={item.book}>
                  <button type="button" role="radio" aria-checked={item.book === review.book} disabled={item.available === 0} onClick={() => { onBook(item.book); setOpen(false); }}>
                    <BookLogo book={item.book} size={26} />
                    <span style={{ flex: 1 }}><strong>{BOOK_TITLES[item.book]}</strong><small>{availability(item, count, false)}</small></span>
                    {item.book === review.book && <Check size={18} color="var(--book-ink)" aria-hidden />}
                  </button>
                </BookBar>
              ))}
            </div>
          )}
          {books.failedSports.length > 0 && (
            <div className="wps-line">
              <span className="wps-amber wps-small">Couldn&apos;t check {books.failedSports.map((sport) => SPORT_LABELS[sport]).join(', ')} prices</span>
              <button type="button" className="wps-link" onClick={books.refetch}>Retry</button>
            </div>
          )}
        </div>
        <p className="wps-dim" style={{ fontSize: 11, marginTop: 10 }}>
          {decimal ? `Estimate for ${count} selected ${count === 1 ? 'pick' : 'picks'} at saved prices. ` : ''}Check final odds at the sportsbook. WagerProof doesn&apos;t place bets.
        </p>
      </div>
      {confirming && review.url && <ConfirmOpen review={review} total={count} onClose={() => setConfirming(false)} />}
    </div>
  );
}

function Started({ watchlist }: { watchlist: Watchlist }) {
  const { user } = useAuth();
  const picks = watchlist.started;
  const finals = useQuery({
    queryKey: ['watchlist', 'finals', user?.id, picks.map((pick) => pick.id).join(',')],
    queryFn: () => fetchFinals(picks),
    enabled: picks.length > 0,
    staleTime: 5 * 60_000,
  });
  return (
    <section>
      <div className="wps-inset-head">
        <h2 style={{ fontWeight: 400 }}>Started or finished</h2>
        <button type="button" className="wps-link" style={{ padding: 0 }} onClick={() => watchlist.removeMany(picks)}>Clear</button>
      </div>
      {finals.isError && (
        <div className="wps-note" style={{ margin: '0 0 8px' }} role="status">
          <span>Couldn&apos;t load final scores.</span>
          <button type="button" className="wps-link" onClick={() => void finals.refetch()}>Try again</button>
        </div>
      )}
      <div className="wps-inset">
        {picks.map((pick) => {
          const final = finals.data?.[gameKey(pick)];
          const grade = gradePick(pick, final);
          const text = finals.isPending ? 'Checking result…' : gradeText(grade, final, pick);
          return (
            <div className="wps-saved is-ticket" key={pick.id}>
              <TeamPair teams={pick} scale={0.88} />
              <span style={{ minWidth: 0 }}>
                <span className="wps-title">{!pick.ticket && <MarketMark kind={marketKind(pick.market, pick.side)} />}<span>{shortTitle(pick)}</span></span>
                <span className="wps-meta">{meta(pick)}</span>
                <span className={`wps-chip ${grade === 'won' ? 'is-won' : grade === 'lost' ? 'is-lost' : 'is-quiet'}`} style={{ marginTop: 5 }}>{text}</span>
              </span>
              <span className="wps-cluster" style={{ gap: 2 }}>{!pick.ticket && <span className="wps-odds">{formatOdds(pick.price) ?? '—'}</span>}<RemoveButton pick={pick} watchlist={watchlist} /></span>
              {pick.ticket && <TicketLegs pick={pick} grade={(leg) => ({ won: 'Won', lost: 'Lost', push: 'Push', void: 'Void', pending: 'Awaiting result' }[gradePick(leg, final)])} />}
            </div>
          );
        })}
      </div>
      <p className="wps-dim" style={{ fontSize: 11, padding: '8px 16px 0' }}>Graded on the line you saved. This tracks picks, not bets you placed.</p>
    </section>
  );
}

export default function WatchlistPage() {
  const isDesktop = useIsDesktopSplit();
  const navigate = useNavigate();
  const watchlist = useWatchlist();
  const { started } = watchlist;
  const upcoming = useMemo(() => groupByGame(watchlist.upcoming), [watchlist.upcoming]);
  // `?book=` picks a sportsbook; old /books links land here with their choice intact.
  const [params, setParams] = useSearchParams();
  const singles = useMemo(() => upcoming.filter((pick) => !pick.ticket), [upcoming]);
  const counted = useMemo(() => singles.filter((pick) => !pick.excluded), [singles]);
  const books = useBookReviews(counted);
  const chosen = params.get('book') ?? '';
  const review = books.reviews.find((item) => item.book === chosen) ?? books.best;
  const setBook = (book: LaunchBook) => setParams((prev) => { const next = new URLSearchParams(prev); next.set('book', book); return next; }, { replace: true });
  // Old links to the separate Results view still show results on their own.
  const resultsOnly = params.get('view') === 'results';
  const none = upcoming.length + started.length === 0;
  const showPicks = upcoming.length > 0 && !resultsOnly;

  // The bets only: no account, agent or anything else about who saved them.
  const text = () => ['My WagerProof Watchlist', ...upcoming.flatMap((pick) => (pick.ticket ? [
    `${pick.title} · ${meta(pick)}`,
    ...pick.ticket.legs.map((leg) => `  ${leg.title} (${formatOdds(leg.price)})`),
    `  Individual prices${pick.ticket.book ? ` at ${pick.ticket.book}` : ''}. No combined quote.`,
  ] : [`${shortTitle(pick)}${pick.price ? ` (${formatOdds(pick.price)})` : ''} · ${meta(pick)}`]))].join('\n');
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(text());
      toast.success('List copied');
    } catch {
      toast.error("Couldn't copy the list.");
    }
  };
  // Desktop browsers mostly lack a share sheet, so the button copies there.
  const share = () => (navigator.share && !isDesktop ? navigator.share({ title: 'WagerProof Watchlist', text: text() }).catch(() => undefined) : copy());

  const actions = !none && (
    <>
      {upcoming.length > 0 && <button type="button" className="wps-round" aria-label="Share Watchlist" title="Share Watchlist" onClick={() => void share()}><Share size={17} /></button>}
      <DropdownMenu>
        <DropdownMenuTrigger asChild><button type="button" className="wps-round" aria-label="Watchlist options"><MoreHorizontal size={20} /></button></DropdownMenuTrigger>
        <DropdownMenuContent align="end" className="wps-menu">
          {upcoming.length > 0 && <DropdownMenuItem onSelect={() => void copy()}><Copy size={16} className="mr-2.5" /> Copy list</DropdownMenuItem>}
          {upcoming.length > 0 && <DropdownMenuItem onSelect={books.refetch}><RefreshCw size={16} className="mr-2.5" /> Refresh prices</DropdownMenuItem>}
          <DropdownMenuItem className="wps-red" onSelect={() => watchlist.removeMany([...upcoming, ...started])}><Trash2 size={16} className="mr-2.5" /> Remove all</DropdownMenuItem>
        </DropdownMenuContent>
      </DropdownMenu>
    </>
  );
  // Tickets alone have nothing to estimate or send to a sportsbook.
  const slip = showPicks && singles.length > 0 && <Slip picks={singles} books={books} review={review} onBook={setBook} showAll={isDesktop} />;

  return (
    <div className="wps wps-scroll">
      <div className={isDesktop ? 'wps-watch is-desk' : 'wps-watch'}>
        <header className="wps-bar">
          {!isDesktop && <button type="button" className="wps-round" aria-label="Back to picks" onClick={() => navigate('/picks')}><ChevronLeft size={21} /></button>}
          <h1>Watchlist</h1>
          <div className="wps-cluster">{actions}</div>
        </header>
        <UndoButton watchlist={watchlist} />
        {none ? (
          <div className="wps-empty">
            <Zap size={46} className="wps-dim" aria-hidden />
            <strong>No saved picks</strong>
            <p>Save a pick to track its line and compare sportsbooks.</p>
            <Link className="wps-btn is-prominent" style={{ marginTop: 10 }} to="/picks">Browse picks</Link>
          </div>
        ) : (
          <div className={isDesktop && slip ? 'wps-watch-cols' : undefined}>
            <div>
              {showPicks && (
                <section>
                  <div className="wps-inset-head"><h2 style={{ fontWeight: 400 }}>Pregame</h2>{singles.length > 0 && <span>{counted.length} selected</span>}</div>
                  <div className="wps-inset">
                    {upcoming.map((pick, index) => {
                      const joined = index > 0 && gameKey(upcoming[index - 1]) === gameKey(pick);
                      return pick.ticket
                        ? <TicketRow key={pick.id} pick={pick} watchlist={watchlist} joined={joined} />
                        : <SavedRow key={pick.id} pick={pick} watchlist={watchlist} review={books.loading ? null : review} joined={joined} />;
                    })}
                  </div>
                </section>
              )}
              {!isDesktop && slip && <div style={{ marginTop: 20 }}>{slip}</div>}
              {started.length > 0 && <Started watchlist={watchlist} />}
              <p className="wps-dim" style={{ fontSize: 11, padding: '14px 16px 0' }}>Saved on this browser for your account.</p>
            </div>
            {isDesktop && slip && <aside aria-label="Estimate and sportsbooks">{slip}</aside>}
          </div>
        )}
      </div>
    </div>
  );
}
