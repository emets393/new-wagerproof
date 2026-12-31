import { TourOptions } from "./TourOptions";
import { useEffect, useRef, useState } from "react";
import { Check, LoaderCircle } from "lucide-react";
import { DEMO_SNAPSHOT_LABEL } from "./agentHero/demoScenarios";

const examples = [
  { source: "Daily brief", question: "Every morning, flag games where at least 10 agents agree on the spread.",
    status: "Checking agent picks", answer: "Morning brief · All 11 agents on the Memphis game backed New Orleans.",
    rows: [["Pelicans +3.5", "7 agents"], ["Pelicans +2.5", "4 agents"]],
    note: "One reason for caution? New Orleans had lost four straight." },
  { source: "Line check", question: "Find a game where the model and sportsbook differ by at least 4 points.",
    status: "Comparing spreads", answer: "The model favored Green Bay by 7.6 points. The book had them giving just 3.",
    rows: [["Sportsbook", "GB −3"], ["WagerProof model", "GB −7.6"]],
    note: "That’s a 4.6-point gap. All five agents who picked the spread backed Green Bay." },
  { source: "Deep dive", question: "How often did Green Bay cover as a home favorite against division rivals?",
    status: "Checking eight seasons", answer: "From 2018 through 2025, Green Bay covered in 13 of those 20 games.",
    rows: [["Home division favorite", "13–7 ATS"], ["At home vs. Minnesota", "5–3 ATS"]],
    note: "Those last eight meetings are a small sample. They’re useful context for the matchup." },
];

export default function AgentConversation({ paused, name, icon }: { paused: boolean; name: string; icon: string }) {
  const [index, setIndex] = useState(0);
  const [phase, setPhase] = useState(0);
  const root = useRef<HTMLDivElement>(null);
  const [visible, setVisible] = useState(false);
  useEffect(() => {
    const observer = new IntersectionObserver(([entry]) => setVisible(entry.isIntersecting), { threshold: .3 });
    observer.observe(root.current!);
    return () => observer.disconnect();
  }, []);
  useEffect(() => {
    if (paused || !visible) return;
    const timer = window.setTimeout(() => {
      if (phase === 4) {
        setIndex(i => (i + 1) % examples.length);
        setPhase(0);
      } else setPhase(phase + 1);
    }, [500, 800, 850, 900, 3800][phase]);
    return () => window.clearTimeout(timer);
  }, [paused, visible, phase, index]);
  const item = examples[index];
  const stage = paused ? 4 : phase;
  return <div className="tour-conversation" ref={root}>
    <header><img src={icon} alt="" />{name}<span>Demo · {DEMO_SNAPSHOT_LABEL.replace("Snapshot · ", "")}</span></header>
    <div key={item.source} className="chat-content">
      <div className="chat-prompt">{item.question}</div>
      {stage >= 1 && <div className="chat-status">{stage === 1 ? <LoaderCircle size={15} className="animate-spin"/> : <Check size={15}/>}
        {stage === 1 ? item.status : "Used WagerProof"}</div>}
      {stage >= 2 && <div>{item.answer}</div>}
      {stage >= 3 && <div className="chat-table">{item.rows.map(([label, value]) =>
        <div key={label}>{label}<strong>{value}</strong></div>)}</div>}
      {stage >= 4 && <div>{item.note}</div>}
    </div>
    <TourOptions className="chat-topics" active={index} paused={paused} label="Example conversations">
      {examples.map(({source}, i) => <button key={source} aria-pressed={index === i}
        onClick={() => { setIndex(i); setPhase(0); }}>{source}</button>)}
    </TourOptions>
  </div>;
}
