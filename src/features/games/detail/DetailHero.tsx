import * as React from 'react';
import { Clock } from 'lucide-react';
import { TeamLogoDiscs } from '@/components/ios';
import { StarButton } from '@/components/StarButton';
import '@/components/surface/surface.css';
import { gameBets } from '@/features/picks/buildPicks';
import { SaveCell } from '@/features/watchlist/SaveButton';
import { WeatherIcon as WeatherIconComponent, IconWind } from '@/utils/weatherIcons';
import { formatMoneyline, formatSpread, formatDateGroupLabel } from '../api/shared';
import { headerContextPills } from './sections/ncaab/ncaabDetail';
import type { GameFeedItem } from '../types';

/** Every full-game line on this matchup. Tapping one saves it to the Watchlist. */
function OddsGrid({ game }: { game: GameFeedItem }) {
  const bets = React.useMemo(() => gameBets(game), [game]);
  const { lines } = game;
  const find = (market: string, side: string) => bets.find((bet) => bet.market === market && bet.side === side);
  const cell = (market: string, side: string, text: string) => {
    const bet = find(market, side);
    return bet ? <SaveCell bet={bet}>{text}</SaveCell> : <span className="wps-cell">–</span>;
  };
  return (
    <div className="wps-oddsgrid" role="group" aria-label="Lines. Select one to save it to your Watchlist.">
      <span /><small>Spread</small><small>Moneyline</small><small>Total</small>
      <b>{game.awayTeam.abbrev}</b>{cell('spreads', 'away', formatSpread(lines.awaySpread))}{cell('h2h', 'away', formatMoneyline(lines.awayML))}{cell('totals', 'over', `O ${lines.total}`)}
      <b>{game.homeTeam.abbrev}</b>{cell('spreads', 'home', formatSpread(lines.homeSpread))}{cell('h2h', 'home', formatMoneyline(lines.homeML))}{cell('totals', 'under', `U ${lines.total}`)}
    </div>
  );
}

/**
 * Detail-pane hero over the team aura: merged logo discs, matchup title,
 * savable spread/moneyline/total grid, weather chips (outdoor sports), admin star.
 */
export function DetailHero({ game, isAdmin }: { game: GameFeedItem; isAdmin: boolean }) {
  const { awayTeam, homeTeam, lines } = game;
  const raw = game.raw as any;

  const showWeather =
    (game.sport === 'nfl' || game.sport === 'cfb') &&
    (raw?.temperature != null || raw?.wind_speed != null || raw?.icon || raw?.icon_code);
  const ncaabPills =
    game.sport === 'ncaab'
      ? headerContextPills({
          neutralSite: raw?.neutral_site,
          tournament: raw?.tournament,
          broadcasts: raw?.broadcasts,
          gameType: raw?.game_type,
        })
      : [];
  const neutralSite = ncaabPills.includes('Neutral');

  return (
    <div className="relative flex flex-col items-center gap-3 px-6 pb-5 pt-8 text-center">
      {isAdmin && game.sport !== 'mlb' && (
        <div className="absolute right-4 top-4">
          <StarButton gameId={game.id} gameType={game.sport} />
        </div>
      )}

      <TeamLogoDiscs
        away={{ logoUrl: awayTeam.logoUrl, abbrev: awayTeam.abbrev, color: awayTeam.colors.primary }}
        home={{ logoUrl: homeTeam.logoUrl, abbrev: homeTeam.abbrev, color: homeTeam.colors.primary }}
        size={72}
        overlap={18}
      />

      <div>
        <h2 className="text-xl font-bold tracking-tight text-foreground">
          {awayTeam.name}{' '}
          <span className="font-semibold text-muted-foreground">{neutralSite ? 'vs' : '@'}</span>{' '}
          {homeTeam.name}
        </h2>
        <div className="mt-1 flex items-center justify-center gap-1.5 text-xs font-semibold text-muted-foreground">
          <Clock className="h-3 w-3" />
          {formatDateGroupLabel(game.gameDate)} ·{' '}
          {game.status === 'postponed' ? 'Postponed' : game.gameTimeLabel}
        </div>
        {ncaabPills.length > 0 && (
          <div className="mt-2 flex flex-wrap items-center justify-center gap-1.5">
            {ncaabPills.map((pill) => (
              <span
                key={pill}
                className="rounded-full bg-primary/15 px-2 py-0.5 text-[10px] font-semibold text-primary ring-1 ring-primary/30"
              >
                {pill}
              </span>
            ))}
          </div>
        )}
      </div>

      <OddsGrid game={game} />

      {showWeather && (
        <div className="flex items-center gap-3 rounded-full border border-black/5 bg-white/50 px-4 py-1.5 backdrop-blur-md dark:border-white/10 dark:bg-white/[0.07]">
          {(raw?.icon || raw?.icon_code) && (
            <WeatherIconComponent
              code={raw.icon || raw.icon_code}
              size={22}
              className="stroke-current text-foreground"
            />
          )}
          {raw?.temperature != null && (
            <span className="text-sm font-bold text-foreground">{Math.round(raw.temperature)}°F</span>
          )}
          {raw?.wind_speed != null && raw.wind_speed > 0 && (
            <span className="flex items-center gap-1 text-xs font-semibold text-muted-foreground">
              <IconWind size={16} className="stroke-current text-blue-500" />
              {Math.round(raw.wind_speed)} mph
            </span>
          )}
        </div>
      )}
    </div>
  );
}
