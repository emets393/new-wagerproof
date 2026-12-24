// Live game state for one lobby: initial fetch + realtime updates for the lobby row, players and this
// question's answers, plus the server clock offset so every screen counts down the same deadline.
import { useEffect, useMemo, useRef, useState } from "react";
import { api, fetchAnswers, fetchLobby, fetchPlayers, sb, type AnswerRow, type Lobby, type Player } from "./api";

export function useServerClock() {
  const [offset, setOffset] = useState(0);
  useEffect(() => {
    let alive = true;
    (async () => {
      const t0 = Date.now();
      const server = new Date(await api.now()).getTime();
      const t1 = Date.now();
      if (alive) setOffset(server - (t0 + t1) / 2);
    })().catch(() => undefined);
    return () => { alive = false; };
  }, []);
  return offset;
}

/** Milliseconds left until `iso` on the server clock, ticking ~10x a second. Frozen at `pausedAt` while paused. */
export function useCountdown(iso: string | null | undefined, offset: number, pausedAt?: string | null) {
  const [now, setNow] = useState(Date.now());
  useEffect(() => {
    if (!iso) return;
    const t = setInterval(() => setNow(Date.now()), 100);
    return () => clearInterval(t);
  }, [iso]);
  if (!iso) return 0;
  const at = pausedAt ? new Date(pausedAt).getTime() : now + offset;
  return Math.max(0, new Date(iso).getTime() - at);
}

/** Seconds since `iso` on the server clock. */
export function useElapsed(iso: string | null | undefined, offset: number, pausedAt?: string | null) {
  const [now, setNow] = useState(Date.now());
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 250);
    return () => clearInterval(t);
  }, []);
  if (!iso) return 0;
  const at = pausedAt ? new Date(pausedAt).getTime() : now + offset;
  return Math.max(0, (at - new Date(iso).getTime()) / 1000);
}

export function useLobby(lobbyId: string | null | undefined) {
  const [lobby, setLobby] = useState<Lobby | null>(null);
  const [players, setPlayers] = useState<Player[]>([]);
  const [answers, setAnswers] = useState<AnswerRow[]>([]);
  const [missing, setMissing] = useState(false);
  const key = useRef("");

  useEffect(() => {
    if (!lobbyId) return;
    let alive = true;
    const refresh = async () => {
      const [l, ps] = await Promise.all([fetchLobby(lobbyId), fetchPlayers(lobbyId)]);
      if (!alive) return;
      if (!l) { setMissing(true); return; }
      setLobby(l); setPlayers(ps);
    };
    refresh();
    const ch = sb.channel(`play-${lobbyId}`)
      .on("postgres_changes", { event: "*", schema: "public", table: "mich_play_lobbies", filter: `id=eq.${lobbyId}` },
        (p: any) => p.new && setLobby(p.new as Lobby))
      .on("postgres_changes", { event: "*", schema: "public", table: "mich_play_players", filter: `lobby_id=eq.${lobbyId}` },
        () => fetchPlayers(lobbyId).then((ps) => alive && setPlayers(ps)))
      .on("postgres_changes", { event: "*", schema: "public", table: "mich_play_answers", filter: `lobby_id=eq.${lobbyId}` },
        (p: any) => {
          const r = p.new as AnswerRow;
          if (!r || !r.player_id) return;
          if (`${r.round}:${r.q_index}` !== key.current) return;
          setAnswers((prev) => [...prev.filter((x) => x.player_id !== r.player_id), r]);
        })
      .subscribe();
    // safety net: realtime can drop on a sleeping phone; a slow poll keeps every screen honest
    const poll = setInterval(refresh, 4000);
    const onFocus = () => refresh();
    window.addEventListener("focus", onFocus);
    document.addEventListener("visibilitychange", onFocus);
    return () => {
      alive = false; clearInterval(poll);
      window.removeEventListener("focus", onFocus);
      document.removeEventListener("visibilitychange", onFocus);
      sb.removeChannel(ch);
    };
  }, [lobbyId]);

  // answers belong to one question: reload them when the question changes
  useEffect(() => {
    if (!lobby) return;
    const k = `${lobby.round}:${lobby.q_index}`;
    if (k === key.current) return;
    key.current = k;
    setAnswers([]);
    fetchAnswers(lobby.id, lobby.round, lobby.q_index).then(setAnswers);
  }, [lobby?.id, lobby?.round, lobby?.q_index]);

  const ranked = useMemo(() => [...players].sort((a, b) => b.score - a.score || a.joined_at.localeCompare(b.joined_at)), [players]);
  return { lobby, players, ranked, answers, missing };
}
