import AgentStory from "@/components/landing/AgentStory";
import { Showcase } from "@/components/landing/PhoneTour";
import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import AgentQuestions, { Rating } from "@/components/landing/AgentQuestions";
import LandingNavBar from "@/components/landing/LandingNavBar";
import { Pause, Play } from "lucide-react";
import { SEO } from "@/components/landing/SEO";
import { StructuredData } from "@/components/landing/StructuredData";
import AgentConnectMenu from "@/components/landing/agentHero/AgentConnectMenu";
import TourConnections from "@/components/landing/TourConnections";
import { ALL_SOCIALS } from "@/lib/socialLinks";
import { trackCTAClick } from "@/lib/mixpanel";
import "./AgentTour.css";

export function Stores() {
  return <div className="tour-stores">
    <a href="https://apps.apple.com/us/app/wagerproof-sports-picks-ai/id6757089957">
      <img src="/agent-tour/apple.svg" alt="Download on the App Store" />
    </a>
    <a href="https://play.google.com/store/apps/details?id=com.wagerproof.mobile">
      <img src="/agent-tour/google.png" alt="Get it on Google Play" />
    </a>
  </div>;
}

export default function NewLanding({ agents = false }: { agents?: boolean }) {
  const [paused, setPaused] = useState(() => matchMedia("(prefers-reduced-motion: reduce)").matches);
  useEffect(() => {
    // A direct link can arrive before the landing route has mounted its sections.
    const id = window.location.hash.slice(1);
    if (!id) return;
    const frame = requestAnimationFrame(() => {
      const target = document.getElementById(id);
      if (target?.closest(".agent-tour main")) target.scrollIntoView({ behavior: "instant" });
    });
    return () => cancelAnimationFrame(frame);
  }, []);
  useEffect(() => {
    const query = matchMedia("(prefers-reduced-motion: reduce)");
    const update = () => setPaused(query.matches);
    query.addEventListener("change", update);
    return () => query.removeEventListener("change", update);
  }, []);
  return <>
    <header className="tour-navigation">
      <LandingNavBar onAccountClick={() => trackCTAClick("Get Started", "Hero", "/account")} />
    </header>
    <div className="agent-tour dark" data-paused={paused}>
    <SEO title={agents ? "Create AI sports betting agents | WagerProof" : "WagerProof | AI agents for sports picks"}
      description="Build your own sports betting agents, explore picks and player props, compare records and save picks to your Watchlist."
      canonical={agents ? "https://wagerproof.bet/ai-agents" : "https://wagerproof.bet/"} />
    <StructuredData type="organization" />
    <StructuredData type="website" />
    <StructuredData type="sitenavigation" />
    <main>
      <div className="tour-hero">
        <h1>{agents ? "Build your own" : "Your own team of"}<br /><span>AI betting agents.</span></h1>
        <p>Get daily picks, build a parlay and open it in your sportsbook.</p>
        <Stores />
        <Rating />
        <Showcase paused={paused} />
        <aside>Demo picks, odds and records.</aside>
      </div>
      <AgentStory paused={paused} />
      <TourConnections paused={paused} />
      <AgentQuestions />
      <div className="tour-close">
        <h2>Build your first agent.</h2>
        <Stores />
        <p>Or connect your AI assistant.</p>
        <AgentConnectMenu />
      </div>
    </main>
    <button className="tour-pause" aria-label={paused ? "Play animations" : "Pause animations"}
      title={paused ? "Play animations" : "Pause animations"} onClick={() => setPaused(!paused)}>
      {paused ? <Play size={16} /> : <Pause size={16} />}
    </button>
    <footer>
      <nav>
        <Link to="/ai-agents">AI agents</Link><Link to="/mobile-app">Mobile app</Link>
        <Link to="/nfl">NFL</Link><Link to="/college-football">College football</Link>
        <a href="/guides/">Guides</a><a href="/stories/">Stories</a><Link to="/mcp">Connect AI</Link>
        <Link to="/play">Michigan trivia</Link><Link to="/press-kit">Press kit</Link>
        <Link to="/support">Support</Link><Link to="/privacy-policy">Privacy</Link><Link to="/terms-and-conditions">Terms</Link>
      </nav>
      <nav>{ALL_SOCIALS.map(s => <a key={s.platform} href={s.url} aria-label={s.label}>
        <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d={s.iconPath} /></svg>
      </a>)}</nav>
      <aside>© {new Date().getFullYear()} WagerProof. For informational purposes only. Past results don’t guarantee future outcomes. WagerProof doesn’t place bets. Please gamble responsibly.</aside>
    </footer>
    </div>
  </>;
}
