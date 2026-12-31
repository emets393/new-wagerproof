import { describe, expect, it } from 'vitest';
import { cardsNeeded, CARD_STEP_PX } from './useDrawnCards';

describe('cardsNeeded', () => {
  it('covers what fits plus two cards, and never more than the rail has', () => {
    expect(cardsNeeded(0, 1100, 24)).toBe(6);
    expect(cardsNeeded(0, 1100, 3)).toBe(3);
    expect(cardsNeeded(CARD_STEP_PX * 23, 1100, 24)).toBe(24);
  });
  it('ignores the bounce past the left edge', () => {
    expect(cardsNeeded(-80, 390, 24)).toBe(cardsNeeded(0, 390, 24));
  });
  it('always reaches past the last card on screen', () => {
    for (let left = 0; left < 24 * CARD_STEP_PX; left += 37) {
      const lastOnScreen = Math.min(23, Math.floor((left + 700) / CARD_STEP_PX));
      expect(cardsNeeded(left, 700, 24)).toBeGreaterThan(lastOnScreen);
    }
  });
});
