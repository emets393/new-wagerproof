import { TicketSportIcon } from '@/components/agents/AgentTicketShell';
import { MARKET_KEYS, SPORTS, type CustomInsights, type MarketKey, type PersonalityParams, type Scale1To5, type Sport } from '@/types/agent';
import { ChoiceRow, Group, OddsRow, ScaleRow, SegmentRow, ToggleRow } from './fields';

export interface ParamProps {
  params: PersonalityParams;
  sports: Sport[];
  onChange: <K extends keyof PersonalityParams>(key: K, value: PersonalityParams[K]) => void;
}

// Labels and wording are the native app's, so a setting reads the same on both.
const RISK = ['Very Safe', 'Conservative', 'Balanced', 'Aggressive', 'High Risk'];
const UNDERDOG = ['Chalk Only', 'Prefer Favs', 'Balanced', 'Prefer Dogs', 'Dogs Only'];
const OVER_UNDER = ['Unders Only', 'Prefer Under', 'Balanced', 'Prefer Over', 'Overs Only'];
const CONFIDENCE = ['Any Edge', 'Low Bar', 'Moderate', 'High Bar', 'Very Picky'];
const MAX_PICKS = ['1 Pick', '2 Picks', '3 Picks', '4 Picks', '5 Picks'];
const PARLAYS = ['Straights Only', 'Rarely', 'Sometimes', 'Often', 'Loves Parlays'];
const LEGS = ['2 Legs', '3 Legs', '4 Legs', '5 Legs', '6 Legs'];
const TRUST = ['Ignore', 'Low Trust', 'Moderate', 'High Trust', 'Full Trust'];
const SENSITIVITY = ['Minimal', 'Low', 'Moderate', 'High', 'Maximum'];
const THRESHOLD = ['55%', '60%', '65%', '70%', '75%'];
const HOME = ['Ignore', 'Slight', 'Moderate', 'Strong', 'Maximum'];
const FORM = ['Ignore', 'Light', 'Moderate', 'Heavy', 'Primary'];
const BET_TYPES = [['any', 'Any'], ['spread', 'Spread'], ['moneyline', 'ML'], ['total', 'Total'], ['prop', 'Props']] as const;
const EMPHASIS = [['off', 'Off'], ['allow', 'Allow'], ['emphasize', 'Emphasize']] as const;
const MARKET_LABELS: Record<MarketKey, string> = { spread: 'Spread', moneyline: 'Moneyline', total: 'Total', team_total: 'Team Total', prop: 'Player Props' };
const SPORT_LABELS: Record<Sport, string> = { nfl: 'NFL', cfb: 'College Football', nba: 'NBA', ncaab: 'College Basketball', mlb: 'MLB' };

type Key<T> = { [K in keyof PersonalityParams]-?: NonNullable<PersonalityParams[K]> extends T ? K : never }[keyof PersonalityParams];

/** Binds a row to one numeric or boolean setting. */
function rows({ params, onChange }: ParamProps) {
  const scale = (key: Key<Scale1To5>, label: string, labels: string[], detail?: string, fallback = 3) => (
    <ScaleRow key={key} label={label} detail={detail} labels={labels} value={(params[key] as number | undefined) ?? fallback} onChange={(value) => onChange(key, value as Scale1To5)} />
  );
  const toggle = (key: Key<boolean>, label: string, detail?: string) => (
    <ToggleRow key={key} label={label} detail={detail} checked={Boolean(params[key])} onChange={(value) => onChange(key, value)} />
  );
  return { scale, toggle };
}

export function SportsGroup({ title, footer, sports, onToggle }: { title?: string; footer?: string; sports: Sport[]; onToggle: (sport: Sport) => void }) {
  return (
    <Group title={title} footer={footer}>
      {SPORTS.map((sport) => <ChoiceRow key={sport} icon={<TicketSportIcon sport={sport} className="h-[22px] w-[22px]" />} title={SPORT_LABELS[sport]} selected={sports.includes(sport)} onClick={() => onToggle(sport)} />)}
    </Group>
  );
}

export function InstinctGroup({ title, ...props }: ParamProps & { title?: string }) {
  const { scale } = rows(props);
  return (
    <Group title={title}>
      {scale('risk_tolerance', 'Risk Tolerance', RISK, 'How much risk is your agent willing to take?')}
      {scale('underdog_lean', 'Underdog Lean', UNDERDOG, 'Does your agent prefer favorites or underdogs?')}
      {scale('over_under_lean', 'Over/Under Lean', OVER_UNDER, 'Does your agent lean towards overs or unders on totals?')}
      {scale('confidence_threshold', 'Confidence Threshold', CONFIDENCE, 'How confident should your agent be before making a pick?')}
    </Group>
  );
}

export function PlaybookGroups(props: ParamProps) {
  const { params, sports, onChange } = props;
  const { scale, toggle } = rows(props);
  const hasFootball = sports.includes('nfl') || sports.includes('cfb');
  const hasNfl = sports.includes('nfl');
  const markets = MARKET_KEYS.filter((market) => market !== 'prop' || hasNfl);
  // Unset means every market, so older agents show all of them ticked.
  const stored = params.allowed_markets?.filter((market) => markets.includes(market)) ?? [];
  const allowed: MarketKey[] = stored.length ? stored : [...markets];
  const toggleMarket = (market: MarketKey) => {
    const next = markets.filter((item) => (item === market ? !allowed.includes(item) : allowed.includes(item)));
    if (next.length) onChange('allowed_markets', next);
  };
  return (
    <>
      <Group title="Bet Selection">
        <SegmentRow label="Preferred Bet Type" value={params.preferred_bet_type} options={BET_TYPES} onChange={(value) => onChange('preferred_bet_type', value as PersonalityParams['preferred_bet_type'])} />
        {scale('max_picks_per_day', 'Max Picks Per Day', MAX_PICKS, 'Maximum number of picks your agent will make on any given day')}
        {toggle('skip_weak_slates', 'Skip Weak Slates', 'Pass on days with few games or poor betting opportunities')}
        {toggle('chase_value', 'Chase Value', 'Seek out bets where odds exceed model probability (positive expected value)')}
        {scale('parlay_appetite', 'Parlay Appetite', PARLAYS, 'Can your agent combine its best plays into multi-leg parlays?', 1)}
        {toggle('parlays_only', 'Parlays Only', 'Force every play into multi-leg parlay tickets. The agent never submits straight picks.')}
      </Group>
      <Group title="Weekly Parlays" footer={hasFootball ? 'Weekly parlays use a separate 3-per-football-week generation budget.' : 'Add NFL or CFB to enable week-long parlays.'}>
        <ToggleRow
          label="Weekly Parlay"
          detail="Each football week, your agent builds one week-long NFL/CFB parlay that stays live through Monday night."
          checked={hasFootball && !!params.weekly_parlay_enabled}
          disabled={!hasFootball}
          onChange={(value) => {
            onChange('weekly_parlay_enabled', value);
            if (value && !params.weekly_parlay_legs) onChange('weekly_parlay_legs', 4);
          }}
        />
        {hasFootball && params.weekly_parlay_enabled && (
          // Five slider stops cover two to six legs.
          <ScaleRow label="Weekly Parlay Legs" detail="How many legs the week-long ticket should target" labels={LEGS} value={(params.weekly_parlay_legs ?? 4) - 1} onChange={(value) => onChange('weekly_parlay_legs', (value + 1) as PersonalityParams['weekly_parlay_legs'])} />
        )}
      </Group>
      <Group title="Markets & Props" footer={hasNfl ? 'Which bet markets this agent may stake, also used as parlay legs. Player props are NFL-only.' : 'Which bet markets this agent may stake. Add NFL to enable player props.'}>
        {markets.map((market) => <ChoiceRow key={market} title={MARKET_LABELS[market]} selected={allowed.includes(market)} onClick={() => toggleMarket(market)} />)}
        {hasNfl && allowed.includes('prop') && <SegmentRow label="Player Props Emphasis" value={params.props_emphasis ?? 'allow'} options={EMPHASIS} onChange={(value) => onChange('props_emphasis', value as PersonalityParams['props_emphasis'])} />}
      </Group>
    </>
  );
}

export function SignalGroups(props: ParamProps) {
  const { params, onChange } = props;
  const { scale, toggle } = rows(props);
  return (
    <>
      <Group title="Data Trust">
        {scale('trust_model', 'Trust WagerProof Model', TRUST, "How much weight to give our predictive model's probabilities")}
        {scale('trust_polymarket', 'Trust Polymarket', TRUST, 'How much weight to give Polymarket prediction market odds')}
        {toggle('polymarket_divergence_flag', 'Polymarket Divergence Flag', 'Flag games where Polymarket significantly differs from Vegas lines')}
      </Group>
      <Group title="Odds Limits">
        <OddsRow label="Max Favorite Odds" type="favorite" value={params.max_favorite_odds} onChange={(value) => onChange('max_favorite_odds', value)} />
        <OddsRow label="Min Underdog Odds" type="underdog" value={params.min_underdog_odds} onChange={(value) => onChange('min_underdog_odds', value)} />
      </Group>
    </>
  );
}

export function SportRuleGroups(props: ParamProps) {
  const { params, sports } = props;
  const { scale, toggle } = rows(props);
  const has = (...list: Sport[]) => list.some((sport) => sports.includes(sport));
  return (
    <>
      {has('nfl', 'cfb') && (
        <Group title="Football Settings">
          {toggle('fade_public', 'Fade the Public', 'Bet against heavy public action on one side')}
          {params.fade_public && scale('public_threshold', 'Public Threshold', THRESHOLD, 'Percentage of public bets required to trigger a fade')}
          {toggle('weather_impacts_totals', 'Weather Impacts Totals', 'Factor in weather conditions for total bets (wind, rain, snow)')}
          {params.weather_impacts_totals && scale('weather_sensitivity', 'Weather Sensitivity', SENSITIVITY, 'How aggressively to adjust for weather conditions')}
        </Group>
      )}
      {has('nba', 'ncaab') && (
        <Group title="Basketball Settings">
          {scale('trust_team_ratings', 'Trust Team Ratings', TRUST, 'How much to trust advanced team ratings (e.g., NET, KenPom)')}
          {toggle('pace_affects_totals', 'Pace Affects Totals', 'Factor team pace into over/under decisions')}
          {toggle('fade_back_to_backs', 'Fade Back-to-Backs', 'Bet against teams playing on consecutive days')}
        </Group>
      )}
      {has('nba') && (
        <Group title="NBA Trends">
          {scale('weight_recent_form', 'Weight Recent Form', FORM, "How much to weigh a team's last 10 games vs. season averages")}
          {toggle('ride_hot_streaks', 'Ride Hot Streaks', 'Bet on teams that are winning consistently')}
          {toggle('fade_cold_streaks', 'Fade Cold Streaks', 'Bet against teams that are losing consistently')}
          {toggle('trust_ats_trends', 'Trust ATS Trends', 'Factor in against-the-spread performance trends')}
          {toggle('regress_luck', 'Regress Luck', 'Expect teams on hot/cold streaks to regress to the mean')}
        </Group>
      )}
      <Group title="Situational Factors">
        {scale('home_court_boost', 'Home Court/Field Boost', HOME, 'How much extra weight to give home teams')}
        {has('ncaab') && toggle('upset_alert', 'Upset Alert', 'Flag potential March Madness upsets based on tournament trends')}
      </Group>
    </>
  );
}

const INSIGHTS: Array<{ key: keyof CustomInsights; title: string; limit: number; detail: string }> = [
  { key: 'betting_philosophy', title: 'Betting Philosophy', limit: 500, detail: 'Describe your overall approach to betting.' },
  { key: 'perceived_edges', title: 'Perceived Edges', limit: 500, detail: 'What unique insights or edges do you think you have?' },
  { key: 'avoid_situations', title: 'Situations to Avoid', limit: 300, detail: 'What types of games or situations should your agent avoid?' },
  { key: 'target_situations', title: 'Target Situations', limit: 300, detail: 'What types of games or situations should your agent prioritize?' },
];

export function InsightGroups({ insights, onChange }: { insights: CustomInsights; onChange: (key: keyof CustomInsights, value: string | null) => void }) {
  return (
    <>
      {INSIGHTS.map(({ key, title, limit, detail }) => {
        const text = insights[key] ?? '';
        return (
          <Group key={key} title={title} footer={<span className="wps-line"><span>{detail}</span><span className={text.length > limit ? 'wps-num wps-red' : 'wps-num'}>{text.length}/{limit}</span></span>}>
            <textarea className="wps-notes" aria-label={title} rows={3} maxLength={limit} placeholder="Add your notes…" value={text} onChange={(event) => onChange(key, event.target.value.trim() ? event.target.value : null)} />
          </Group>
        );
      })}
    </>
  );
}
