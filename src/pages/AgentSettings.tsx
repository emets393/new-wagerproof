import { useEffect, useMemo, useState } from 'react';
import { ChevronLeft, Trash2 } from 'lucide-react';
import { useNavigate, useParams } from 'react-router-dom';
import {
  AlertDialog, AlertDialogAction, AlertDialogCancel, AlertDialogContent, AlertDialogDescription,
  AlertDialogFooter, AlertDialogHeader, AlertDialogTitle, AlertDialogTrigger,
} from '@/components/ui/alert-dialog';
import { AgentHead } from '@/components/agents/AgentHead';
import { AgentHeadPicker } from '@/components/agents/AgentHeadPicker';
import { Group, InsightGroups, InstinctGroup, PlaybookGroups, SignalGroups, SportRuleGroups, SportsGroup, ToggleRow } from '@/components/agents/creation';
import { useAgentEntitlements } from '@/hooks/useAgentEntitlements';
import { useAgent, useDeleteAgent, useUpdateAgent } from '@/hooks/useAgents';
import { CustomInsights, PersonalityParams, Sport, US_TIMEZONES, toggleSportSelection } from '@/types/agent';
import { agentSpriteIndex } from '@/utils/agentSprites';
import '@/components/surface/surface.css';

interface AgentSettingsForm {
  name: string;
  avatar_emoji: string;
  avatar_color: string;
  sprite_index: number;
  preferred_sports: Sport[];
  personality_params: PersonalityParams;
  custom_insights: CustomInsights;
  is_public: boolean;
  is_active: boolean;
  auto_generate: boolean;
  auto_generate_time: string;
  auto_generate_timezone: string;
}

export default function AgentSettings() {
  const navigate = useNavigate();
  const { id } = useParams<{ id: string }>();
  const { data: agent, isLoading } = useAgent(id);
  const updateMutation = useUpdateAgent();
  const deleteMutation = useDeleteAgent();
  const { isAdmin, isPro, canUseAutopilot } = useAgentEntitlements();

  const [form, setForm] = useState<AgentSettingsForm | null>(null);
  const [savedSnapshot, setSavedSnapshot] = useState('');
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!agent) return;
    const nextForm: AgentSettingsForm = {
      name: agent.name,
      avatar_emoji: agent.avatar_emoji,
      avatar_color: agent.avatar_color,
      sprite_index: agentSpriteIndex(agent.id, agent.sprite_index),
      preferred_sports: agent.preferred_sports,
      personality_params: agent.personality_params,
      custom_insights: agent.custom_insights,
      is_public: agent.is_public,
      is_active: agent.is_active,
      auto_generate: agent.auto_generate,
      auto_generate_time: agent.auto_generate_time || '09:00',
      auto_generate_timezone: agent.auto_generate_timezone || 'America/New_York',
    };
    setForm(nextForm);
    setSavedSnapshot(JSON.stringify(nextForm));
  }, [agent]);

  const isDirty = useMemo(() => Boolean(form && JSON.stringify(form) !== savedSnapshot), [form, savedSnapshot]);

  const updatePersonality = <K extends keyof PersonalityParams>(key: K, value: PersonalityParams[K]) => {
    setForm((prev) => prev ? { ...prev, personality_params: { ...prev.personality_params, [key]: value } } : prev);
  };

  const updateInsight = (key: keyof CustomInsights, value: string | null) => {
    setForm((prev) => prev ? { ...prev, custom_insights: { ...prev.custom_insights, [key]: value } } : prev);
  };

  const toggleSport = (sport: Sport) => {
    setForm((prev) => prev ? { ...prev, preferred_sports: toggleSportSelection(prev.preferred_sports, sport) } : prev);
  };

  const handleSave = async () => {
    if (!id || !form) return;
    setError(null);
    if (form.name.trim().length === 0) return setError('Give your agent a name before saving.');
    if (form.preferred_sports.length === 0) return setError('Select at least one sport for this agent.');

    try {
      const cleanForm = { ...form, name: form.name.trim() };
      await updateMutation.mutateAsync({ agentId: id, data: cleanForm });
      setForm(cleanForm);
      setSavedSnapshot(JSON.stringify(cleanForm));
    } catch (err: any) {
      setError(err instanceof Error ? err.message : err?.message || 'Failed to save settings.');
    }
  };

  const handleDelete = async () => {
    if (!id) return;
    setError(null);
    try {
      await deleteMutation.mutateAsync(id);
      navigate('/agents');
    } catch (err: any) {
      setError(err?.message || 'Failed to delete agent.');
    }
  };

  const bar = (
    <div className="wps-bar" style={{ position: 'sticky', top: 0, zIndex: 10, padding: '0 16px', background: 'var(--wps-page)' }}>
      <button type="button" className="wps-round" aria-label="Back to agent" onClick={() => navigate(`/agents?selected=${id}`)}><ChevronLeft size={22} /></button>
      <h1>Settings</h1>
      <button type="button" className="wps-link" style={{ fontWeight: 700 }} disabled={!isDirty || updateMutation.isPending} onClick={() => void handleSave()}>{updateMutation.isPending ? 'Saving…' : 'Save'}</button>
    </div>
  );

  if (isLoading) return <div className="wps"><div className="wps-scroll">{bar}<div className="wps-column" aria-hidden><div className="wps-skeleton" style={{ height: 220 }} /><div className="wps-skeleton" /></div></div></div>;
  if (!form) return <div className="wps"><div className="wps-scroll">{bar}<div className="wps-empty"><strong>Agent not found</strong><p>It may be private or deleted.</p></div></div></div>;

  const params = { params: form.personality_params, sports: form.preferred_sports, onChange: updatePersonality };
  const canPublish = isPro || isAdmin;

  return (
    <div className="wps">
      <div className="wps-scroll">
        {bar}
        {error && <p role="alert" className="wps-red" style={{ padding: '10px 16px 0', textAlign: 'center' }}>{error}</p>}
        <div className="wps-column wps-settings" style={{ paddingTop: 0 }}>
          <div>
          <Group title="Identity">
            <div style={{ display: 'grid', placeItems: 'center' }}><AgentHead agentId={id ?? ''} spriteIndex={form.sprite_index} color={form.avatar_color} size={98} /></div>
            <input className="wps-notes" style={{ minHeight: 48, fontSize: 17 }} aria-label="Agent name" placeholder="Agent name" maxLength={50} value={form.name} onChange={(event) => setForm({ ...form, name: event.target.value })} />
            <AgentHeadPicker value={form.sprite_index} color={form.avatar_color} onChange={(sprite_index) => setForm({ ...form, sprite_index })} onColorChange={(avatar_color) => setForm({ ...form, avatar_color })} />
          </Group>
          <SportsGroup title="Sports" footer="Pick at least one sport this agent should cover." sports={form.preferred_sports} onToggle={toggleSport} />
          </div>
          <div className="is-strategy">
          <InstinctGroup title="Core Personality" {...params} />
          <PlaybookGroups {...params} />
          <SignalGroups {...params} />
          <SportRuleGroups {...params} />
          <InsightGroups insights={form.custom_insights} onChange={updateInsight} />
          </div>
          <div>
          <Group title="Autopilot" footer={canUseAutopilot ? 'A backup time lets this agent check the board in the background. Pausing the agent also switches Autopilot off.' : 'Pro subscribers get daily auto-generation. Free users can still manually generate.'}>
            <ToggleRow label="Agent active" checked={form.is_active} onChange={(is_active) => setForm({ ...form, is_active, auto_generate: is_active ? form.auto_generate : false })} />
            <ToggleRow label="Use a backup time" checked={form.auto_generate} disabled={!form.is_active || !canUseAutopilot} onChange={(auto_generate) => setForm({ ...form, auto_generate })} />
            {form.auto_generate && form.is_active && canUseAutopilot && (
              <div className="wps-line">
                <span className="wps-field">Backup time</span>
                <span style={{ display: 'flex', gap: 8 }}>
                  <input type="time" className="wps-input wps-pick" aria-label="Backup time" value={form.auto_generate_time} onChange={(event) => setForm({ ...form, auto_generate_time: event.target.value })} />
                  <select className="wps-input wps-pick" aria-label="Timezone" value={form.auto_generate_timezone} onChange={(event) => setForm({ ...form, auto_generate_timezone: event.target.value })}>
                    {US_TIMEZONES.map((zone) => <option key={zone.value} value={zone.value}>{zone.label}</option>)}
                  </select>
                </span>
              </div>
            )}
          </Group>
          <Group title="Visibility" footer={canPublish ? 'Public agents appear on the leaderboard. Pick history and performance become visible.' : 'Only Pro users can make agents public.'}>
            <ToggleRow label="Public agent" checked={form.is_public} disabled={!canPublish} onChange={(is_public) => setForm({ ...form, is_public })} />
          </Group>
          <Group title="Danger Zone" footer="Deleting is permanent. Picks and performance history are lost.">
            <AlertDialog>
              <AlertDialogTrigger asChild>
                <button type="button" className="wps-choice wps-red" disabled={deleteMutation.isPending}><Trash2 size={19} />{deleteMutation.isPending ? 'Deleting…' : 'Delete Agent'}</button>
              </AlertDialogTrigger>
              <AlertDialogContent>
                <AlertDialogHeader><AlertDialogTitle>Delete {form.name}?</AlertDialogTitle><AlertDialogDescription>This cannot be undone. The agent and every related pick will be permanently removed.</AlertDialogDescription></AlertDialogHeader>
                <AlertDialogFooter><AlertDialogCancel>Keep agent</AlertDialogCancel><AlertDialogAction className="bg-destructive text-destructive-foreground hover:bg-destructive/90" onClick={handleDelete}>Delete agent</AlertDialogAction></AlertDialogFooter>
              </AlertDialogContent>
            </AlertDialog>
          </Group>
          </div>
        </div>
      </div>
    </div>
  );
}
