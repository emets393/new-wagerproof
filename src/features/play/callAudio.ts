// Hear the Call audio. The clips are copyrighted broadcast calls, so they are NOT served from the site: the TV
// laptop loads the "hail-trivia-calls" folder once (bleeped/NN.mp3 + clean/NN.mp3) and keeps it in IndexedDB.
// Phones never need audio. The server only knows whether this TV has them (lobby.calls_ready).
const DB = "hail-trivia-calls", STORE = "clips";
export type CallKind = "bleeped" | "clean";

function open(): Promise<IDBDatabase> {
  return new Promise((res, rej) => {
    const r = indexedDB.open(DB, 1);
    r.onupgradeneeded = () => r.result.createObjectStore(STORE);
    r.onsuccess = () => res(r.result);
    r.onerror = () => rej(r.error);
  });
}
async function tx<T>(mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  const db = await open();
  return new Promise((res, rej) => {
    const r = fn(db.transaction(STORE, mode).objectStore(STORE));
    r.onsuccess = () => res(r.result);
    r.onerror = () => rej(r.error);
  });
}

/** Number of calls with both versions stored. */
export async function callCount(): Promise<number> {
  try {
    const keys = (await tx("readonly", (s) => s.getAllKeys())) as string[];
    const ids = (k: CallKind) => new Set(keys.filter((x) => x.startsWith(k + "/")).map((x) => x.split("/")[1]));
    const clean = ids("clean");
    return [...ids("bleeped")].filter((id) => clean.has(id)).length;
  } catch { return 0; }
}

/** Store the clips from a picked folder (input webkitdirectory). Returns how many calls are now complete. */
export async function storeFolder(files: FileList | File[]): Promise<number> {
  for (const f of Array.from(files)) {
    const m = (f.webkitRelativePath || f.name).match(/(bleeped|clean)\/([^/]+)\.mp3$/i);
    if (!m) continue;
    const blob = new Blob([await f.arrayBuffer()], { type: "audio/mpeg" });
    await tx("readwrite", (s) => s.put(blob, `${m[1].toLowerCase()}/${m[2]}`));
  }
  return callCount();
}

const urls = new Map<string, string>();
/** An object URL for one clip, or null if this laptop doesn't have it. */
export async function callUrl(kind: CallKind, id: string): Promise<string | null> {
  const key = `${kind}/${id}`;
  if (urls.has(key)) return urls.get(key)!;
  const blob = (await tx("readonly", (s) => s.get(key))) as Blob | undefined;
  if (!blob) return null;
  const u = URL.createObjectURL(blob);
  urls.set(key, u);
  return u;
}
