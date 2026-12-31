import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { ChevronRight } from 'lucide-react';
import { Sheet } from '@/components/surface/Sheet';
import { supabase } from '@/integrations/supabase/client';
import catalog from './agentMedals.json';

type Medal = (typeof catalog.medals)[number];
interface Award { achievement_id: string; grade: number; earned_on: string }
const GRADES = ['Bronze', 'Silver', 'Gold'];

const art = (medal: Medal, award?: Award) =>
  `/medals/${medal.id.slice(6).replace(/\./g, '-')}${medal.grades === 3 && (award?.grade ?? 1) < 3 ? `-g${award?.grade ?? 1}` : ''}.webp`;
const day = (date: string) => new Date(`${date.slice(0, 10)}T12:00:00`).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });

function MedalButton({ medal, award, onClick }: { medal: Medal; award?: Award; onClick: () => void }) {
  return (
    <button type="button" className={award ? 'wps-medal' : 'wps-medal is-locked'} aria-label={`${medal.name}, ${award ? 'earned' : 'locked'}`} onClick={onClick}>
      <img src={art(medal, award)} alt="" width={68} height={68} loading="lazy" />{medal.name}
    </button>
  );
}

/** Awards come from the server's ledger only. Without it the shelf stays off the page. */
export function AgentMedals({ agentId }: { agentId: string }) {
  const [open, setOpen] = useState(false);
  const [selected, setSelected] = useState<Medal | null>(null);
  const { data } = useQuery({
    queryKey: ['agents', 'medals', agentId],
    retry: false,
    queryFn: async (): Promise<Award[]> => {
      const { data: rows, error } = await (supabase as any).rpc('get_agent_medals', { p_avatar_id: agentId });
      if (error) throw error;
      return rows ?? [];
    },
  });
  if (!data) return null;
  const awards = new Map(data.map((award) => [award.achievement_id, award]));
  const earned = catalog.medals.filter((medal) => awards.has(medal.id))
    .sort((a, b) => awards.get(b.id)!.earned_on.localeCompare(awards.get(a.id)!.earned_on));
  const next = catalog.families.flatMap((family) => catalog.medals.find((medal) => medal.family === family.id && !awards.has(medal.id)) ?? []);
  const award = selected ? awards.get(selected.id) : undefined;
  const view = (medal: Medal) => <MedalButton key={medal.id} medal={medal} award={awards.get(medal.id)} onClick={() => setSelected(medal)} />;
  return (
    <section className="wps-block">
      <button type="button" className="wps-headline" onClick={() => setOpen(true)}>
        <h3 className="wps-h2">Achievements</h3><span className="wps-dim wps-num">{earned.length} earned<ChevronRight size={15} aria-hidden /></span>
      </button>
      <div className="wps-medals">{[...earned, ...next].map(view)}</div>
      <Sheet open={open} onOpenChange={setOpen} title="Achievements">
        {catalog.families.map((family) => (
          <section key={family.id}>
            <h3 className="wps-h3" style={{ padding: '18px 0 10px' }}>{family.name}</h3>
            <div className="wps-medals is-grid">{catalog.medals.filter((medal) => medal.family === family.id).map(view)}</div>
          </section>
        ))}
      </Sheet>
      <Sheet open={selected !== null} onOpenChange={(next) => { if (!next) setSelected(null); }} title="Achievement">
        {selected && (
          <div className="wps-empty" style={{ padding: '12px 12px 24px' }}>
            <img src={art(selected, award)} alt="" width={124} height={124} style={award ? undefined : { filter: 'saturate(0.22)', opacity: 0.5 }} />
            <strong>{selected.name}</strong>
            <span className={award ? 'wps-green' : undefined}>{award ? `${selected.grades === 3 ? GRADES[award.grade - 1] : 'Earned'} · ${day(award.earned_on)}` : 'Locked'}</span>
            <p style={{ color: 'var(--wps-ink)' }}>{selected.rule}</p>
            <p className="wps-small">{catalog.families.find((family) => family.id === selected.family)?.note}</p>
          </div>
        )}
      </Sheet>
    </section>
  );
}
