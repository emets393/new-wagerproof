import { SPORTSBOOK_PREF_KEY } from '@/features/games/detail/sportsbooks/quotes';

export function preferredBookKeys(): Set<string> {
  try {
    const raw = localStorage.getItem(SPORTSBOOK_PREF_KEY) || '';
    return new Set(raw.split(',').map((key) => key.trim()).filter(Boolean));
  } catch {
    return new Set();
  }
}
