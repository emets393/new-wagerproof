import { useEffect, useRef, useState } from 'react';
import { ArrowLeftRight, ChevronLeft, Copy, Crosshair, LineChart, Shield, SlidersHorizontal } from 'lucide-react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { AgentHead } from '@/components/agents/AgentHead';
import { AgentHeadPicker } from '@/components/agents/AgentHeadPicker';
import { ChoiceRow, Group, InsightGroups, InstinctGroup, NameField, PlaybookGroups, SignalGroups, SportRuleGroups, SportsGroup } from '@/components/agents/creation';
import { useAgentEntitlements } from '@/hooks/useAgentEntitlements';
import { useAgent, useCreateAgent, usePresetArchetypes, useUserAgents } from '@/hooks/useAgents';
import {
  DEFAULT_CUSTOM_INSIGHTS, DEFAULT_PERSONALITY_PARAMS, INITIAL_FORM_STATE, toggleSportSelection,
  type AgentWithPerformance, type ArchetypeId, type CreateAgentFormState, type PersonalityParams, type PresetArchetype,
} from '@/types/agent';
import { getAgentColorPair } from '@/utils/agentColors';
import { agentSpriteIndex } from '@/utils/agentSprites';
import '@/components/surface/surface.css';

// The native builder's eight pages, in its order and words.
const STEPS = [
  { key: 'sports', title: 'Choose your sports', detail: 'Select one or more leagues for your agent to follow.' },
  { key: 'style', title: 'Pick a style', detail: 'Choose how your agent evaluates bets.' },
  { key: 'instincts', title: 'Set its instincts', detail: 'Balance risk, underdogs, and confidence.' },
  { key: 'playbook', title: 'Choose its playbook', detail: 'Pick bet types, markets, and daily limits.' },
  { key: 'signals', title: 'Choose its signals', detail: 'Set how much each source influences a pick.' },
  { key: 'rules', title: 'Set sport rules', detail: 'Weigh the factors that matter in each league.' },
  { key: 'insights', title: 'Add your insights', detail: 'Tell your agent what you look for. This is optional.' },
  { key: 'identity', title: 'Meet your agent', detail: 'Give your agent a name, shape, and color.' },
] as const;

const PRESET_STYLE: Partial<Record<ArchetypeId, { icon: typeof Shield; detail: string }>> = {
  contrarian: { icon: ArrowLeftRight, detail: 'Looks for value against the crowd.' },
  chalk_grinder: { icon: Shield, detail: 'Favors teams expected to win.' },
  plus_money_hunter: { icon: Crosshair, detail: 'Looks for underdogs and plus odds.' },
};
const FIRST_PRESETS = 3;

// Start on a random head so new agents don't all look alike.
const newForm = (): CreateAgentFormState => ({ ...INITIAL_FORM_STATE, sprite_index: Math.floor(Math.random() * 8) });

const copyForm = (source: AgentWithPerformance): CreateAgentFormState => ({
  preferred_sports: [...source.preferred_sports],
  archetype: source.archetype,
  name: `${source.name} Copy`.slice(0, 50),
  avatar_emoji: source.avatar_emoji,
  avatar_color: source.avatar_color,
  sprite_index: agentSpriteIndex(source.id, source.sprite_index),
  personality_params: { ...source.personality_params },
  custom_insights: { ...source.custom_insights },
  auto_generate: false,
  auto_generate_time: source.auto_generate_time,
  auto_generate_timezone: source.auto_generate_timezone,
});

export default function AgentCreate() {
  const navigate = useNavigate();
  const [searchParams] = useSearchParams();
  const copyId = searchParams.get('copy') || undefined;
  const { data: copySource, isLoading: copyLoading } = useAgent(copyId);
  const { data: presets = [], isLoading: presetsLoading, error: presetsError, refetch: refetchPresets } = usePresetArchetypes();
  const { data: agents } = useUserAgents();
  const { canCreateAnotherAgent, isPro } = useAgentEntitlements();
  const createMutation = useCreateAgent();

  // A copy opens on its style, with Sports one step back.
  const [index, setIndex] = useState(copyId ? 1 : 0);
  const [form, setForm] = useState<CreateAgentFormState>(newForm);
  const [style, setStyle] = useState<string | null>(null);
  const [ownLook, setOwnLook] = useState(false);
  const [allPresets, setAllPresets] = useState(false);
  const [submitError, setSubmitError] = useState<string | null>(null);
  const page = useRef<HTMLDivElement>(null);
  const step = STEPS[index];

  const patch = (change: Partial<CreateAgentFormState>) => setForm((previous) => ({ ...previous, ...change }));
  const setParam = <K extends keyof PersonalityParams>(key: K, value: PersonalityParams[K]) =>
    setForm((previous) => ({ ...previous, personality_params: { ...previous.personality_params, [key]: value } }));

  const chooseCopy = (source: AgentWithPerformance) => { setForm(copyForm(source)); setStyle('copy'); setOwnLook(false); };
  const copied = useRef(false);
  useEffect(() => {
    if (copySource && !copied.current) { copied.current = true; chooseCopy(copySource); }
  }, [copySource]);
  useEffect(() => { page.current?.scrollTo({ top: 0 }); }, [index]);

  // Picking the same style again keeps whatever has been tuned since.
  const chooseCustom = () => {
    if (style === 'custom') return;
    patch({
      archetype: null, personality_params: { ...DEFAULT_PERSONALITY_PARAMS }, custom_insights: { ...DEFAULT_CUSTOM_INSIGHTS },
      ...(style === 'copy' ? { name: '', auto_generate: true } : {}),
    });
    setStyle('custom');
  };
  const choosePreset = (preset: PresetArchetype, order: number) => {
    if (style === preset.id) return;
    patch({
      archetype: preset.id,
      personality_params: { ...DEFAULT_PERSONALITY_PARAMS, ...preset.personality_params },
      custom_insights: { ...DEFAULT_CUSTOM_INSIGHTS, ...preset.custom_insights },
      ...(ownLook ? {} : { sprite_index: order % 8, avatar_color: preset.color || form.avatar_color }),
      ...(style === 'copy' ? { name: '', auto_generate: true } : {}),
    });
    setStyle(preset.id);
  };

  const canContinue = !createMutation.isPending && (
    step.key === 'sports' ? form.preferred_sports.length > 0
      : step.key === 'style' ? style !== null
        : step.key === 'identity' ? form.name.trim().length > 0 && form.preferred_sports.length > 0
          : true);

  const create = async () => {
    setSubmitError(null);
    const active = agents?.filter((agent) => agent.is_active).length || 0;
    if (!canCreateAnotherAgent(active, agents?.length || 0)) {
      setSubmitError(isPro ? 'Agent limit reached: 10 active and 30 total.' : 'Free plan supports 1 active agent. Upgrade for more.');
      return;
    }
    try {
      // The column is required and older apps still show it, though no one picks an emoji any more.
      const created = await createMutation.mutateAsync({ ...form, name: form.name.trim(), avatar_emoji: form.avatar_emoji || '🤖' });
      navigate(`/agents?selected=${created.id}`);
    } catch (error) {
      setSubmitError(error instanceof Error ? error.message : 'Failed to create agent.');
    }
  };
  const advance = () => { if (canContinue) { if (index === STEPS.length - 1) void create(); else setIndex(index + 1); } };
  const back = () => { setSubmitError(null); if (index === 0) navigate(copyId ? `/agents?selected=${copyId}` : '/agents'); else setIndex(index - 1); };

  const shown = allPresets ? presets : presets.slice(0, FIRST_PRESETS);
  const params = { params: form.personality_params, sports: form.preferred_sports, onChange: setParam };
  const [tint] = getAgentColorPair(form.avatar_color);

  return (
    <div className="wps">
      <form className="wps-setup" style={{ '--tint': tint } as React.CSSProperties} onSubmit={(event) => { event.preventDefault(); advance(); }}>
        <div className="wps-setup-top">
          <button type="button" aria-label="Back" onClick={back} disabled={createMutation.isPending}><ChevronLeft size={24} /></button>
          <div className="wps-progress" role="progressbar" aria-label="Agent setup" aria-valuemin={1} aria-valuemax={STEPS.length} aria-valuenow={index + 1} aria-valuetext={`Step ${index + 1} of ${STEPS.length}`}>
            <i style={{ width: `${((index + 1) / STEPS.length) * 100}%` }} />
          </div>
        </div>
        <div className="wps-scroll wps-setup-body" ref={page}>
          <div className="wps-setup-page">
            <header>
              <AgentHead agentId="new-agent" spriteIndex={form.sprite_index} color={form.avatar_color} size={96} />
              <h1>{step.title}</h1>
              <p className="wps-dim">{step.detail}</p>
            </header>

            {step.key === 'sports' && <SportsGroup sports={form.preferred_sports} onToggle={(sport) => patch({ preferred_sports: toggleSportSelection(form.preferred_sports, sport) })} />}
            {step.key === 'style' && (
              <Group>
                {copyId && (
                  <ChoiceRow
                    single
                    icon={<Copy size={20} />}
                    title="Copy this build"
                    detail={copySource ? `Start with ${copySource.name}’s strategy.` : copyLoading ? 'Loading agent…' : 'This agent is no longer available.'}
                    selected={style === 'copy'}
                    disabled={!copySource}
                    onClick={() => { if (copySource && style !== 'copy') chooseCopy(copySource); }}
                  />
                )}
                <ChoiceRow single icon={<SlidersHorizontal size={20} />} title="Custom" detail="Start with balanced settings." selected={style === 'custom'} onClick={chooseCustom} />
                {shown.map((preset, order) => {
                  const look = PRESET_STYLE[preset.id];
                  const Icon = look?.icon ?? LineChart;
                  return <ChoiceRow key={preset.id} single icon={<Icon size={20} />} title={preset.name} detail={look?.detail ?? preset.description} selected={style === preset.id} onClick={() => choosePreset(preset, order)} />;
                })}
                {presetsLoading && <p className="wps-dim">Loading presets…</p>}
                {presetsError && <div className="wps-line"><span className="wps-dim">Couldn’t load presets.</span><button type="button" className="wps-link" onClick={() => void refetchPresets()}>Retry</button></div>}
                {!allPresets && presets.length > FIRST_PRESETS && <div><button type="button" className="wps-link" onClick={() => setAllPresets(true)}>More styles</button></div>}
              </Group>
            )}
            {step.key === 'instincts' && <InstinctGroup {...params} />}
            {step.key === 'playbook' && <PlaybookGroups {...params} />}
            {step.key === 'signals' && <SignalGroups {...params} />}
            {step.key === 'rules' && <SportRuleGroups {...params} />}
            {step.key === 'insights' && <InsightGroups insights={form.custom_insights} onChange={(key, value) => setForm((previous) => ({ ...previous, custom_insights: { ...previous.custom_insights, [key]: value } }))} />}
            {step.key === 'identity' && (
              <div style={{ display: 'grid', gap: 22 }}>
                <NameField value={form.name} onChange={(name) => patch({ name })} taken={!!agents?.some((agent) => agent.name.toLowerCase() === form.name.trim().toLowerCase())} />
                <AgentHeadPicker value={form.sprite_index} color={form.avatar_color} onChange={(sprite_index) => { setOwnLook(true); patch({ sprite_index }); }} onColorChange={(avatar_color) => { setOwnLook(true); patch({ avatar_color }); }} />
              </div>
            )}
          </div>
        </div>
        <div className="wps-setup-foot">
          {submitError && <p role="alert" className="wps-red" style={{ paddingBottom: 10, textAlign: 'center' }}>{submitError}</p>}
          <button type="submit" className="wps-btn is-prominent is-wide" disabled={!canContinue}>
            {index < STEPS.length - 1 ? 'Continue' : createMutation.isPending ? 'Creating…' : 'Create my agent'}
          </button>
        </div>
      </form>
    </div>
  );
}
