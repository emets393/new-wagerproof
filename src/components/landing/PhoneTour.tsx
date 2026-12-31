import { useEffect, useRef, useState } from 'react';
import { ChevronLeft, ChevronRight, Pause, Play, X } from 'lucide-react';
import AgentCompanions from './AgentCompanions';
import PhoneSplash from './PhoneSplash';
import { FeedScreen, FlowScreen, Phone, RosterScreen, type PhoneFrame } from './PhoneScreens';
import { full, timeline } from './story/ParlayScript';

const phones = ['Agents', 'How it works', 'Picks'];
const descriptions = [
  'Three pinned agents with their records and net units, followed by four agents with seven-day trends.',
  'Pick a style, swipe to get picks, then select three for a parlay and open your sportsbook.',
  'The Picks feed shows matchups, odds, projections and picks from your agents.',
];
// The center phone uses the same picks, stake steps and book as the full Watchlist demo.
const frames: (PhoneFrame & { ms: number })[] = [
  { screen: 'style', ms: 880 },
  { screen: 'style', selected: true, ms: 1140 },
  { screen: 'style', selected: true, press: true, ms: 360 },
  { screen: 'agent', ms: 790 },
  { screen: 'agent', swipe: true, ms: 840 },
  { screen: 'research', ms: 1250 },
  { screen: 'research', ready: true, ms: 980 },
  ...timeline
    .filter((view) => !view.exit && view.target === undefined)
    .map((view) => ({
      screen: 'watchlist' as const,
      view,
      ms: view.open ? 2180 : view.adjust || view.press ? view.ms : view.saved.every(Boolean) ? view.ms : 620,
    })),
];
const still: PhoneFrame = { screen: 'watchlist', view: full };
const none = full.saved.map(() => false);
function LivePhones({ paused }: { paused: boolean }) {
  const [index, setIndex] = useState(0);
  const [showStill, setShowStill] = useState(paused);
  const [visible, setVisible] = useState(false);
  const [zoom, setZoom] = useState<number | null>(null);
  const [held, setHeld] = useState(false);
  const stage = useRef<HTMLDivElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const { ms } = frames[index];
  const playing = visible && !paused && !held && (zoom === null || zoom === 1);
  const frame = paused && showStill ? still : frames[index];
  const saved = frame.screen === 'watchlist' ? frame.view.saved : none;
  useEffect(() => {
    const observer = new IntersectionObserver(([entry]) => setVisible(entry.intersectionRatio >= 0.15), {
      threshold: 0.15,
    });
    observer.observe(stage.current!);
    return () => observer.disconnect();
  }, []);
  useEffect(() => {
    if (!playing) return;
    setShowStill(false);
    const id = setTimeout(() => setIndex((current) => (current + 1) % frames.length), ms);
    return () => clearTimeout(id);
  }, [index, playing, ms]);
  function display(id: number, animated: boolean) {
    return (
      <Phone>
        {id === 0 ? (
          <RosterScreen animated={animated} saved={saved} />
        ) : id === 1 ? (
          <FlowScreen frame={frame} animated={animated} />
        ) : (
          <FeedScreen animated={animated} saved={saved} />
        )}
      </Phone>
    );
  }
  const cycle = (by: number) => setZoom((current) => ((current ?? 0) + by + phones.length) % phones.length);
  return (
    <>
      <div className="tour-stage" ref={stage}>
        <div className="tour-devices">
          {phones.map((label, i) => (
            <div className="tour-phone" key={label}>
              {display(i, playing && zoom === null)}
              <button
                className="phone-enlarge"
                aria-label={'Enlarge ' + label + ' preview'}
                aria-haspopup="dialog"
                onClick={() => {
                  setZoom(i);
                  dialog.current?.showModal();
                }}
              />
            </div>
          ))}
        </div>
        <div className="phone-glow" aria-hidden />
        <AgentCompanions paused={paused || zoom !== null} />
      </div>
      <dialog
        ref={dialog}
        className="phone-zoom"
        aria-label={zoom === null ? 'Phone preview' : phones[zoom] + ' preview'}
        onClose={() => {
          setZoom(null);
          setHeld(false);
        }}
        onClick={(e) => {
          if (e.target === dialog.current) dialog.current.close();
        }}
        onKeyDown={(e) => {
          if (e.key === 'ArrowRight') cycle(1);
          if (e.key === 'ArrowLeft') cycle(-1);
        }}
      >
        {zoom !== null && (
          <>
            <div className="tour-phone" role="img" aria-label={descriptions[zoom]}>
              {display(zoom, !paused && !held)}
            </div>
            <div className="phone-zoom-tools">
              <button aria-label="Previous phone" onClick={() => cycle(-1)}>
                <ChevronLeft />
              </button>
              <b>{phones[zoom]}</b>
              <button aria-label="Next phone" onClick={() => cycle(1)}>
                <ChevronRight />
              </button>
              {zoom === 1 && !paused && (
                <button aria-label={held ? 'Play preview' : 'Pause preview'} onClick={() => setHeld(!held)}>
                  {held ? <Play /> : <Pause />}
                </button>
              )}
              <button aria-label="Close preview" onClick={() => dialog.current?.close()}>
                <X />
              </button>
            </div>
          </>
        )}
      </dialog>
    </>
  );
}

export function Showcase({ paused }: { paused?: boolean }) {
  // The separate mobile download page uses the original static native captures.
  if (paused !== undefined) return <LivePhones paused={paused} />;
  return (
    <div className="tour-stage">
      <div className="tour-devices">
        <img className="tour-phone" src="/agent-tour/roster.webp" alt="My agents" />
        <img className="tour-phone" src="/agent-tour/feed.webp" alt="Picks feed" />
        <img className="tour-phone" src="/agent-tour/profile.webp" alt="Agent record" />
      </div>
      <PhoneSplash index={0} paused />
    </div>
  );
}
