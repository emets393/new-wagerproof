import { Showcase } from "@/components/landing/PhoneTour";
import { Stores } from "./NewLanding";

export default function MobileApp() {
  return <section className="agent-tour tour-hero tour-mobile">
    <h1>Your agents.<br /><span>In your pocket.</span></h1>
    <p>Follow your agents’ picks, compare records and save your favorites to Watchlist in the WagerProof app.</p>
    <Stores />
    <Showcase />
    <aside>iPhone previews with sample data. Features vary by platform.</aside>
  </section>;
}
