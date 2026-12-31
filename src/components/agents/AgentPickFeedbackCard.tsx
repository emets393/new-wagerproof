import { useState } from 'react';
import { ChevronRight, MessageSquareWarning } from 'lucide-react';
import { toast } from 'sonner';
import { Sheet } from '@/components/surface/Sheet';
import { useAuth } from '@/contexts/AuthContext';
import { submitAgentPickFeedback } from '@/services/agentPickFeedbackService';
import type { AgentParlay, AgentPick, AgentProfile } from '@/types/agent';

/** "How did we do?" under an agent's picks. Reports go to `agent_pick_feedback` for review. */
export function AgentPickFeedbackCard({ agent, picks, parlays }: { agent: AgentProfile; picks: AgentPick[]; parlays: AgentParlay[] }) {
  const { user } = useAuth();
  const [open, setOpen] = useState(false);
  const [description, setDescription] = useState('');
  const [sending, setSending] = useState(false);
  const [failed, setFailed] = useState(false);

  const submit = async () => {
    if (sending || !user?.id) return;
    setSending(true);
    setFailed(false);
    try {
      // The native apps report open tickets first, and only fall back to history without any.
      const openPicks = picks.filter((pick) => pick.result === 'pending');
      const openParlays = parlays.filter((parlay) => parlay.result === 'pending');
      const hasOpen = openPicks.length + openParlays.length > 0;
      await submitAgentPickFeedback({
        userId: user.id, agent, userDescription: description.trim(),
        picks: hasOpen ? openPicks : picks, parlays: hasOpen ? openParlays : parlays,
      });
      setDescription('');
      setOpen(false);
      toast.success('Thanks for the feedback', { description: `We’ll review ${agent.name}’s picks.` });
    } catch {
      // The text stays in the box so a retry doesn't mean typing it again.
      setFailed(true);
    } finally {
      setSending(false);
    }
  };

  return (
    <>
      <button type="button" className="wps-more" onClick={() => setOpen(true)}>
        <MessageSquareWarning size={18} className="wps-dim" />How did we do?<span className="wps-small" style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>Report a mistake<ChevronRight size={15} /></span>
      </button>
      <Sheet open={open} onOpenChange={setOpen} title="Report a mistake" done="Cancel">
        <p className="wps-dim" style={{ margin: '8px 0 14px' }}>What went wrong with {agent.name}’s picks? This is optional, and the picks are attached for you.</p>
        <textarea className="wps-notes wps-report" aria-label="What went wrong" maxLength={1000} value={description} onChange={(event) => setDescription(event.target.value)} placeholder="Wrong line, wrong team, reasoning that doesn’t match…" />
        {failed && <p className="wps-red wps-small" role="alert">That didn’t send. Check your connection and try again.</p>}
        <button type="button" className="wps-btn is-green is-wide" style={{ marginTop: 14 }} disabled={sending} onClick={() => void submit()}>{sending ? 'Sending…' : failed ? 'Try again' : 'Send report'}</button>
      </Sheet>
    </>
  );
}
