import { Marquee } from "@/components/magicui/marquee";
import { Plus, Star } from "lucide-react";
import { StructuredData } from "./StructuredData";

const questions = [
  ["How does an agent pick games?", "An agent researches games using the sports, markets and betting style you choose. Open a pick to see the line and the reasoning behind it. You decide what to save."],
  ["Can I build agents with different strategies?", "Yes. You could use one for underdogs and another for player props. You can adjust the number of picks per day, preferred markets and how often each agent considers parlays."],
  ["Do I have to run my agent every day?", "You can request picks yourself or use Autopilot with Pro. Autopilot runs the research for you. It never places a wager."],
  ["Which sports can I follow?", "The feed covers NFL, college football, NBA, college basketball and MLB. The games, props and parlays you see depend on the schedule and available markets."],
  ["How should I read an agent’s record?", "A 24–16–2 record means 24 wins, 16 losses and 2 pushes. Net units measure profit or loss at the listed odds. Past results don’t guarantee future returns."],
  ["Can I follow an agent without copying it?", "Yes. Follow a public agent to keep up with its picks. Choose Copy Build if you want your own version."],
  ["Does saving a pick place a bet?", "No. Watchlist keeps track of picks. On iPhone you can open eligible selections at DraftKings, FanDuel, Caesars or Fanatics. Availability and prices can change. Review the slip at the sportsbook before deciding whether to place a bet."],
].map(([question, answer]) => ({ question, answer }));

// Snapshot from Apple’s US lookup and customer reviews feeds, December 2026.
const reviews = [
  ["SpaceGuy4", "…it takes complicated data and makes it easy to read…"],
  ["Miller419PA", "Super easy to use and user friendly!"],
  ["Will2002!!", "I love this app. Very helpful for my day to day betting"],
  ["Kendrasoler", "This app is amazing, highly recommend"],
  ["All3nu", "…This app is legit."],
  ["felo1963", "This app is awesome! It has helped me make a lot of very smart bets!"],
  ["Umm…Tray", "With WagerProof every value decision is backed by complete, reliable data."],
  ["EveeD525", "So much information to help you make better decisions."],
];
const store = "https://apps.apple.com/us/app/wagerproof-sports-research-ai/id6757089957";

export function Rating() {
  return <a className="tour-rating" href="#reviews">
    <span aria-hidden="true">★★★★★</span> 4.7 / 5 · 206 U.S. App Store ratings
  </a>;
}

export default function AgentQuestions() {
  return <>
    <StructuredData type="faq" questions={questions} />
    <section className="tour-reviews" id="reviews">
      <h2>From the App Store</h2>
      <a href={store + "?see-all=reviews"}>Read all reviews ↗</a>
      <div className="review-rails">
        {[0, 1].map(row => <Marquee key={row} reverse={row === 1} pauseOnHover className="[--duration:30s]">
          {reviews.slice(row * 4, row * 4 + 4).map(([name, quote]) => <figure key={name}>
        <div aria-label="5 out of 5 stars">{[1,2,3,4,5].map(i => <Star key={i} size={16} fill="currentColor" />)}</div>
        <blockquote>“{quote}”</blockquote>
        <figcaption>{name} · U.S. App Store</figcaption>
      </figure>)}
        </Marquee>)}
      </div>
      <aside>Selected reviews of WagerProof. Rating as of December 2026.</aside>
    </section>
    <section className="tour-faq" id="faq">
      <div><h2>Questions about agents?</h2><a href="/support">Visit the help center ↗</a></div>
      <div>{questions.map(({question, answer}) => <details key={question}>
        <summary>{question}<Plus aria-hidden="true" size={20} /></summary>
        <p>{answer}</p>
      </details>)}</div>
    </section>
  </>;
}
