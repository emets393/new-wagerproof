import { useEffect, useRef, type ReactNode } from "react";

export function TourOptions({ label, active, paused, children, className = "" }: {
  label: string; active: number; paused: boolean; children: ReactNode; className?: string;
}) {
  const rail = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const row = rail.current!;
    const button = row.children[active] as HTMLElement;
    if (!button) return;
    const center = () => row.scrollTo({
      left: button.offsetLeft + (button.offsetWidth - row.clientWidth) / 2,
      behavior: paused ? "instant" : "smooth",
    });
    const observer = new ResizeObserver(center);
    observer.observe(row);
    return () => observer.disconnect();
  }, [active, paused]);
  return <div ref={rail} className={`tour-options ${className}`} role="group" aria-label={label}>{children}</div>;
}
