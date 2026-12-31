import { useEffect, useRef, useState } from "react";

export function useTourPreview<T>(items: readonly T[], paused: boolean, firstDuration = 2500) {
  const section = useRef<HTMLElement>(null);
  const [index, setIndex] = useState(0);
  const [visible, setVisible] = useState(false);
  const [selection, setSelection] = useState<number | null>(null);
  useEffect(() => {
    const observer = new IntersectionObserver(([entry]) => {
      setVisible(entry.intersectionRatio >= .25);
    }, { threshold: .25 });
    observer.observe(section.current!);
    return () => observer.disconnect();
  }, []);
  useEffect(() => {
    if (paused || !visible) return;
    // Give someone who taps a preview time to read it before resuming.
    const timer = window.setTimeout(() => {
      setSelection(null);
      setIndex(i => (i + 1) % items.length);
    }, selection !== null ? 7500 : index === 0 ? firstDuration : 2500);
    return () => clearTimeout(timer);
  }, [index, items.length, firstDuration, paused, visible, selection]);

  return { section, view: items[index], select: (i: number) => {
    setSelection(Date.now());
    setIndex(i);
  } };
}
