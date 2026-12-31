import { useTourPreview } from "./useTourPreview";
import { TourOptions } from "./TourOptions";
import { useRef, useState } from "react";
import { ArrowUpRight, Check, Copy, Monitor, X, LockKeyhole, PanelsTopLeft } from "lucide-react";
import AgentConnectMenu from "./agentHero/AgentConnectMenu";
import AgentConversation from "./AgentConversation";
import { Link } from "react-router-dom";
import { MCP_ENDPOINT, MCP_PROVIDERS } from "@/features/mcp/mcpContent";
import muse from "@/assets/mcp/providers/muse.svg";
import { copyToClipboard } from "./agentHero/copyToClipboard";

const views = [
  { key: "board", label: "Matchups", alt: "Today's Outliers with Bills–Dolphins, Celtics–Knicks, Warriors–Lakers and top agent picks" },
  { key: "trends", label: "Market trends", alt: "Spread and moneyline trends for the sample games" },
  { key: "history", label: "Historical Trends", alt: "Historical Trends showing NFL home and away spread records and a research prompt" },
];

const prompt = `Add WagerProof as a custom MCP connector using ${MCP_ENDPOINT} and show me how to sign in.`;
const assistants = [
  ...MCP_PROVIDERS.filter(p => p.key === "claude" || p.key === "chatgpt").map(provider => ({
    ...provider,
    instructions: provider.guides.mcp.setupDescription,
    url: provider.guides.mcp.setupUrl,
    payload: MCP_ENDPOINT,
    label: "URL",
  })),
  {
    key: "muse", name: "Muse", icon: muse, label: "prompt", payload: prompt,
    instructions: "Send this prompt in a new Muse chat. Follow the setup instructions and sign in to WagerProof.",
    url: `https://muse.ai/chat?prompt=${encodeURIComponent(prompt)}`,
  },
];

export default function TourConnections({ paused }: { paused: boolean }) {
  const { section, view, select } = useTourPreview(views, paused);
  const dialog = useRef<HTMLDialogElement>(null);
  const [app, setApp] = useState(assistants[0]);
  const [copied, setCopied] = useState("");
  const [failed, setFailed] = useState("");
  async function copy() {
    try {
      await copyToClipboard(app.payload);
      setCopied(app.key);
      setFailed("");
    } catch {
      setFailed(app.key);
      setCopied("");
    }
  }
  return <>
    <section id="connect" className="tour-connect">
      <div>
        <small>AI ASSISTANTS</small>
        <h2>Automate your sports research.</h2>
        <p>Connect Claude, ChatGPT or Muse to WagerProof’s Pro data. Ask about a matchup or compare odds with our projections. If your assistant supports scheduling, set up a daily report.</p>
        <div className="tour-providers" role="group" aria-label="Choose an assistant">
          {assistants.map(item => <button key={item.key} aria-pressed={app.key === item.key}
            onClick={() => { setApp(item); setCopied(""); setFailed(""); }}>
            <img width="38" height="38" alt="" src={item.icon} />{item.name}
          </button>)}
        </div>
        <div className="tour-agent-menu"><AgentConnectMenu /></div>
        <button className="tour-help" onClick={() => dialog.current?.showModal()}>Setup guide for {app.name}</button>
      </div>
      <AgentConversation paused={paused} name={app.name} icon={app.icon}/>
      <dialog className="tour-setup" ref={dialog} aria-label={`Connect to ${app.name}`}>
        <button className="tour-dismiss" aria-label="Close setup" onClick={() => dialog.current?.close()}><X size={20}/></button>
        <div aria-live="polite">
          <h3>Connect to {app.name}</h3>
          <p>{app.instructions}</p>
          <code>{app.payload}</code>
          {failed === app.key && <p>Copy the {app.label} above manually.</p>}
        </div>
        <div className="tour-actions">
          <button onClick={copy}>{copied === app.key ? <><Check size={16}/> Copied</> : <><Copy size={16}/> Copy {app.label}</>}</button>
          <a href={app.url} target="_blank" rel="noopener noreferrer">Open {app.name} <ArrowUpRight size={17}/></a>
        </div>
        <Link to="/mcp" className="tour-help">More assistants and setup guides</Link>
      </dialog>
    </section>
    <section ref={section} id="web-app" className="tour-desktop">
      <small><Monitor size={17}/> WAGERPROOF ON DESKTOP</small>
      <h2>A full-sized web app for pro-level data.</h2>
      <p>Compare today’s lines with model projections. Check how often a team covered the spread in similar games.</p>
      <TourOptions className="web-views" active={views.indexOf(view)} paused={paused} label="Preview the web app">
        {views.map((item, i) => <button key={item.key} aria-pressed={item.key === view.key}
          onClick={() => select(i)}>{item.label}</button>)}
      </TourOptions>
      <figure>
        <div className="tour-laptop">
          <div className="tour-browser" aria-hidden="true">
            <i/><i/><i/><span><LockKeyhole size={11}/> wagerproof.bet/{view.key === "history" ? "historical-trends" : "today-in-sports"}</span><PanelsTopLeft size={14}/>
          </div>
          <div className="tour-web-capture">
            {views.map(item => <img key={item.key} aria-hidden={item !== view}
              loading="lazy" src={`/agent-tour/${item.key}-mac.webp`} alt={item.alt} />)}
          </div>
        </div>
        <div className="tour-hinge" aria-hidden="true" />
        <figcaption>Sample matchups, picks and trends. Some features require Pro.</figcaption>
      </figure>
      <Link className="tour-launch" to="/account">Open the web app <ArrowUpRight size={18}/></Link>
    </section>
  </>;
}
