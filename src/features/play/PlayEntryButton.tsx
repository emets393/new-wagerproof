// The way into the Michigan trivia game from the main site: bottom of the landing page (signed out) and
// bottom of the settings popup (signed in). Kept free of game imports so it adds nothing to those pages' bundles.
import { Link } from "react-router-dom";

export default function PlayEntryButton({ className = "" }: { className?: string }) {
  return (
    <Link to="/play"
      className={`group relative inline-flex items-center gap-3 overflow-hidden rounded-2xl px-5 py-3 font-bold uppercase tracking-wider text-[#00274c] shadow-lg transition hover:-translate-y-0.5 ${className}`}
      style={{ background: "linear-gradient(180deg,#ffd84d,#ffcb05)", boxShadow: "0 4px 0 #c99a00, 0 10px 24px rgba(255,203,5,0.25)" }}>
      <span className="grid h-8 w-8 place-items-center rounded-lg bg-[#00274c] text-[#ffcb05] text-lg leading-none">🏈</span>
      <span className="flex flex-col text-left leading-tight">
        <span className="text-[15px]">Play Michigan Trivia</span>
        <span className="text-[10px] font-semibold tracking-[0.18em] text-[#00274c]/70">Party game · TV + phones</span>
      </span>
    </Link>
  );
}
