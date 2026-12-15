// Michigan trivia party game: client side of research/michigan-trivia/play_schema.sql.
// The server owns the clock, the answer key and scoring; this file only calls its RPCs and keeps the
// host/seat secrets in localStorage so a refreshed phone or laptop keeps its place in the game.
import { collegeFootballSupabase as sb } from "@/integrations/supabase/college-football-client";

export type Phase = "lobby" | "pick" | "video" | "rules" | "question" | "reveal" | "finished";
export type GameType =
  | "season_trivia" | "guess_player" | "guess_stat_line" | "guess_season"
  | "the_game" | "name_them_all" | "best_at_number" | "top5" | "hear_the_call";

export interface Lobby {
  id: string; code: string; phase: Phase; round: number; q_index: number;
  season_from: number; season_to: number;
  game_type: GameType | null; picker_id: string | null; video: number | null; pick_preview: GameType | null; host_player_id: string | null; paused_at: string | null;
  calls_ready: boolean;
  call_replays: number;   // host's "Play again" count; the TV replays the clip when it changes   // this TV has the Hear the Call clips loaded (callAudio.ts)
  phase_started_at: string; phase_ends_at: string | null;
  question: any; reveal: any;
}
export interface Player {
  id: string; lobby_id: string; nickname: string; color: number; score: number;
  joined_at: string; last_seen: string;
}
export interface AnswerRow {
  lobby_id: string; round: number; q_index: number; player_id: string;
  picks: any[]; is_final: boolean; hints: number; points: number; correct: number;
}

async function rpc<T = any>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await sb.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data as T;
}

// ── Local identity ──────────────────────────────────────────────────────────────────────────────
// The family key is the no-repeat key for questions: one per host laptop, so the next match on the same TV
// never replays a question.
export function familyKey(): string {
  let k = localStorage.getItem("mich-play-family");
  if (!k) {
    k = crypto.randomUUID();
    localStorage.setItem("mich-play-family", k);
  }
  return k;
}
export interface HostSession { lobbyId: string; code: string; hostKey: string }
export interface SeatSession { lobbyId: string; code: string; playerId: string; seatKey: string; nickname: string }
const read = <T,>(k: string): T | null => {
  try { return JSON.parse(localStorage.getItem(k) || "null"); } catch { return null; }
};
export const hostSession = () => read<HostSession>("mich-play-host");
export const seatSession = () => read<SeatSession>("mich-play-seat");
export const clearSeat = () => localStorage.removeItem("mich-play-seat");
export const clearHost = () => localStorage.removeItem("mich-play-host");

// ── RPCs ────────────────────────────────────────────────────────────────────────────────────────
export const api = {
  now: () => rpc<string>("play_now"),
  async create(from: number, to: number) {
    const r = await rpc<{ lobby_id: string; code: string; host_key: string }>("play_create",
      { p_family: familyKey(), p_from: from, p_to: to });
    const s: HostSession = { lobbyId: r.lobby_id, code: r.code, hostKey: r.host_key };
    localStorage.setItem("mich-play-host", JSON.stringify(s));
    return s;
  },
  async join(code: string, nickname: string) {
    const r = await rpc<{ lobby_id: string; player_id: string; seat_key: string; code: string }>("play_join",
      { p_code: code, p_nickname: nickname });
    const s: SeatSession = { lobbyId: r.lobby_id, code: r.code, playerId: r.player_id, seatKey: r.seat_key, nickname };
    localStorage.setItem("mich-play-seat", JSON.stringify(s));
    return s;
  },
  setRange: (h: HostSession, from: number, to: number) =>
    rpc("play_set_range", { p_lobby: h.lobbyId, p_host: h.hostKey, p_from: from, p_to: to }),
  start: (h: HostSession) => rpc("play_start", { p_lobby: h.lobbyId, p_host: h.hostKey }),
  pickAsHost: (h: HostSession, game: GameType) =>
    rpc("play_pick", { p_lobby: h.lobbyId, p_game: game, p_host: h.hostKey }),
  pickAsPlayer: (s: SeatSession, game: GameType) =>
    rpc("play_pick", { p_lobby: s.lobbyId, p_game: game, p_player: s.playerId, p_seat: s.seatKey }),
  claimHost: (s: SeatSession) => rpc("play_claim_host", { p_player: s.playerId, p_seat: s.seatKey }),
  /** Host actions from the host player's phone: set_range | start | preview | pick | advance | rematch | pause | resume */
  host: (s: SeatSession, action: string, args: Record<string, unknown> = {}) =>
    rpc("play_host", { p_player: s.playerId, p_seat: s.seatKey, p_action: action, p_args: args }),
  previewAsHost: (h: HostSession, game: GameType) =>
    rpc("play_preview", { p_lobby: h.lobbyId, p_game: game, p_host: h.hostKey }),
  previewAsPlayer: (s: SeatSession, game: GameType) =>
    rpc("play_preview", { p_lobby: s.lobbyId, p_game: game, p_player: s.playerId, p_seat: s.seatKey }),
  setCalls: (h: HostSession, ready: boolean) =>
    rpc("play_set_calls", { p_lobby: h.lobbyId, p_host: h.hostKey, p_ready: ready }),
  replayCall: (h: HostSession) => rpc("play_replay_call", { p_lobby: h.lobbyId, p_host: h.hostKey }),
  advance: (h: HostSession) => rpc("play_advance", { p_lobby: h.lobbyId, p_host: h.hostKey }),
  close: (h: HostSession) => rpc("play_close", { p_lobby: h.lobbyId, p_host: h.hostKey }),
  rematch: (h: HostSession) => rpc("play_rematch", { p_lobby: h.lobbyId, p_host: h.hostKey }),
  heartbeat: (s: SeatSession) => rpc("play_heartbeat", { p_player: s.playerId, p_seat: s.seatKey }),
  submit: (s: SeatSession, answer: Record<string, unknown>, final = true) =>
    rpc<{ locked?: boolean; correct?: boolean; duplicate?: boolean; spots?: number[] }>("play_submit",
      { p_player: s.playerId, p_seat: s.seatKey, p_answer: answer, p_final: final }),
  hint: (s: SeatSession) => rpc<any>("play_hint", { p_player: s.playerId, p_seat: s.seatKey }),
};

// ── Reads ───────────────────────────────────────────────────────────────────────────────────────
export async function fetchLobby(id: string) {
  const { data } = await sb.from("mich_play_lobbies").select("*").eq("id", id).maybeSingle();
  return data as Lobby | null;
}
export async function fetchPlayers(lobbyId: string) {
  const { data } = await sb.from("mich_play_players").select("*").eq("lobby_id", lobbyId).order("joined_at");
  return (data || []) as Player[];
}
export async function fetchAnswers(lobbyId: string, round: number, q: number) {
  const { data } = await sb.from("mich_play_answers").select("*")
    .eq("lobby_id", lobbyId).eq("round", round).eq("q_index", q);
  return (data || []) as AnswerRow[];
}

export interface PlayerOption { player_id: number; player: string; position: string; first_year: number; last_year: number; search: string }
// Every answerable player (all answers come from mich_q_players), with aliases folded into a search string so
// "Shoelace" or "Chris Calloway" find the right man.
let optionsCache: Promise<PlayerOption[]> | null = null;
export function playerOptions(): Promise<PlayerOption[]> {
  if (optionsCache) return optionsCache;
  optionsCache = (async () => {
    const { data: ps } = await sb.from("mich_q_players").select("player_id,player,position,first_year,last_year").limit(2000);
    const ids = new Set((ps || []).map((p: any) => p.player_id));
    const aliases = new Map<number, string[]>();
    for (let from = 0; ; from += 1000) {
      const { data } = await sb.from("mich_player_aliases").select("player_id,alias,kind")
        .neq("kind", "surname").range(from, from + 999);
      for (const a of data || []) {
        if (!ids.has(a.player_id)) continue;
        aliases.set(a.player_id, [...(aliases.get(a.player_id) || []), a.alias]);
      }
      if (!data || data.length < 1000) break;
    }
    const norm = (s: string) => s.toLowerCase().normalize("NFD").replace(/[^a-z0-9 ]/g, "");
    return (ps || []).map((p: any) => ({
      ...p, search: norm([p.player, ...(aliases.get(p.player_id) || [])].join(" | ")),
    })).sort((a: PlayerOption, b: PlayerOption) => b.last_year - a.last_year);
  })();
  return optionsCache;
}
export const normalize = (s: string) => s.toLowerCase().normalize("NFD").replace(/[^a-z0-9 ]/g, "");

export { sb };
