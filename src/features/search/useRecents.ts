import { useCallback, useEffect, useState } from 'react';
import { useAuth } from '@/contexts/AuthContext';

const LIMIT = 5;

function read(key: string): string[] {
  try {
    const saved: unknown = JSON.parse(window.localStorage.getItem(key) ?? '[]');
    return Array.isArray(saved) ? saved.filter((item): item is string => typeof item === 'string').slice(0, LIMIT) : [];
  } catch {
    return [];
  }
}

export function withRecent(recents: string[], query: string): string[] {
  const text = query.trim();
  if (text.length < 2) return recents;
  return [text, ...recents.filter((item) => item.toLowerCase() !== text.toLowerCase())].slice(0, LIMIT);
}

/** The last five searches, kept on this device per account. */
export function useRecents() {
  const { user } = useAuth();
  const key = `wagerproof:search-recents:${user?.id ?? 'anon'}`;
  const [recents, setRecents] = useState<string[]>(() => read(key));
  useEffect(() => setRecents(read(key)), [key]);
  const write = useCallback((next: string[]) => {
    setRecents(next);
    try { window.localStorage.setItem(key, JSON.stringify(next)); } catch { /* A blocked store only costs the history. */ }
  }, [key]);
  return {
    recents,
    commit: useCallback((query: string) => write(withRecent(read(key), query)), [key, write]),
    clear: useCallback(() => write([]), [write]),
  };
}
