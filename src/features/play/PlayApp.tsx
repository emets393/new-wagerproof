// /play: the Michigan trivia party game. Standalone full-screen pages, outside the site's app layout.
//   /play            choose: host on this screen (TV) or join on a phone; /play?code=ABCD (the QR) joins directly
//   /play/host       the TV
//   /play/join       a phone
// Backend: research/michigan-trivia/play_schema.sql (CFB Supabase project).
import { useEffect } from "react";
import { Link, Route, Routes, useSearchParams } from "react-router-dom";
import { Tv, Smartphone } from "lucide-react";
import "./play.css";
import HostScreen from "./HostScreen";
import PhoneScreen from "./PhoneScreen";
import { Backdrop, Brand } from "./components/ui";
import { hostSession, seatSession } from "./api";

function useFonts() {
  useEffect(() => {
    const id = "play-fonts";
    if (document.getElementById(id)) return;
    const l = document.createElement("link");
    l.id = id; l.rel = "stylesheet";
    l.href = "https://fonts.googleapis.com/css2?family=Anton&family=Oswald:wght@400;500;600;700&display=swap";
    document.head.appendChild(l);
    const prev = document.title;
    document.title = "Hail Trivia · Michigan Football";
    return () => { document.title = prev; };
  }, []);
}

function Home() {
  const [params] = useSearchParams();
  const code = params.get("code");
  if (code) return <PhoneScreen initialCode={code} />;
  const seat = seatSession(), host = hostSession();
  return (
    <div className="play-root">
      <Backdrop /><div className="play-stripes top-0" />
      <div className="relative z-10 min-h-svh flex flex-col items-center justify-center gap-12 px-6">
        <Brand />
        <div className="grid sm:grid-cols-2 gap-5 w-full max-w-3xl">
          <Link to="/play/host" className="play-glass p-7 flex flex-col items-center gap-3 hover:play-maize-edge transition">
            <Tv className="h-12 w-12 text-[color:var(--maize)]" />
            <div className="play-display text-3xl">Host on this screen</div>
            <div className="text-white/60 text-center">Put this on the TV. Everyone joins from their phone.</div>
            {host && <div className="play-label text-xs text-[color:var(--maize)]">Resume game {host.code}</div>}
          </Link>
          <Link to="/play/join" className="play-glass p-7 flex flex-col items-center gap-3 hover:play-maize-edge transition">
            <Smartphone className="h-12 w-12 text-[color:var(--maize)]" />
            <div className="play-display text-3xl">Join a game</div>
            <div className="text-white/60 text-center">Enter the code on the TV.</div>
            {seat && <div className="play-label text-xs text-[color:var(--maize)]">Rejoin {seat.code} as {seat.nickname}</div>}
          </Link>
        </div>
      </div>
    </div>
  );
}

export default function PlayApp() {
  useFonts();
  return (
    <Routes>
      <Route path="/play" element={<Home />} />
      <Route path="/play/host" element={<HostScreen />} />
      <Route path="/play/join" element={<PhoneScreen />} />
      <Route path="/play/*" element={<Home />} />
    </Routes>
  );
}
