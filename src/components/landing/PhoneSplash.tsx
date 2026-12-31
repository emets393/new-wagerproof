import { useEffect, useId, useRef } from "react";

import { AgentSportsGear } from "./AgentSportsGear";
import { fitGear, companion } from "./agentOutline";

export default function PhoneSplash({ index, paused }: { index: number; paused: boolean }) {
  const root = useRef<HTMLDivElement>(null);
  const gradient = useId().replace(/:/g, "");
  useEffect(() => {
    if (paused) return;
    const scene = root.current!;
    const face = scene.querySelector(".peek-body")!;
    let frame = 0;
    const draw = () => {
      frame = 0;
      const rect = scene.getBoundingClientRect();
      const progress = Math.max(0, Math.min(1, (innerHeight - rect.top) / (innerHeight + rect.height)));
      const morph = (1 - Math.cos(Math.PI * progress * 2)) / 2;
      const pose = companion(index, morph, -15 + morph * 24);
      face.setAttribute("d", pose.body);
      scene.querySelector(".peek-eyes path")!.setAttribute("d", pose.eyes);
      scene.querySelector(".agent-hat")!.setAttribute("transform", fitGear(index, morph));
      scene.style.setProperty("--reveal", String(index === 0 ? .78 + .22 * morph : morph));
    };
    const update = () => { if (!frame) frame = requestAnimationFrame(draw); };
    const observer = new IntersectionObserver(([entry]) => {
      if (entry.isIntersecting) {
        update();
        window.addEventListener("scroll", update, { passive: true, capture: true });
        window.addEventListener("resize", update);
      } else detach();
    });
    function detach() {
      window.removeEventListener("scroll", update, true);
      window.removeEventListener("resize", update);
      cancelAnimationFrame(frame);
      frame = 0;
    }
    observer.observe(scene);
    return () => {
      observer.disconnect();
      detach();
      face.setAttribute("d", companion(index, 0).body);
      scene.querySelector(".peek-eyes path")!.setAttribute("d", companion(index, 0).eyes);
      scene.querySelector(".agent-hat")!.setAttribute("transform", fitGear(index, 0));
      scene.style.removeProperty("--reveal");
    };
  }, [paused, index]);
  return <div ref={root} className="phone-splash" aria-hidden="true">
    <svg className="splash-ink" preserveAspectRatio="none" viewBox="0 0 540 540" fill="currentColor">
      <defs><linearGradient id={gradient} x1="0" y1="1" x2="1" y2="0">
        <stop stopColor="var(--ink-deep)" /><stop offset=".65" stopColor="currentColor" /><stop offset="1" stopColor="var(--ink-light)" />
      </linearGradient></defs>
      <path fill={`url(#${gradient})`} d="M54 392C-25 327 70 245 126 210C159 188 86 166 102 134C119 98 184 150 251 125C351 87 442 14 481 70C513 116 419 169 448 188C468 203 515 154 527 182C543 224 426 245 444 278C462 312 521 264 510 314C497 370 381 366 377 410C370 500 304 478 268 438C215 380 116 451 54 392Z" />
      <path d="M34 278Q41 221 104 217Q65 227 34 278M399 394Q476 366 490 386Q493 409 399 394M64 168C29 170 12 118 37 124Q53 127 64 168" />
      <circle cx="40" cy="428" r="8"/><circle cx="508" cy="135" r="10"/><circle cx="524" cy="110" r="4"/>
      <path fill="var(--ink-light)" d="M89 430Q91 458 117 460Q91 462 89 490Q86 462 61 460Q86 458 89 430M467 272Q469 291 487 293Q469 295 467 314Q465 295 447 293Q465 291 467 272" />
    </svg>
    <div className="peek-head">
      <svg viewBox="0 0 100 100">
        <path className="peek-body" transform="translate(50 50)" d={companion(index, 0).body} fill="var(--buddy)" />
        <g fill="white" className="peek-eyes">
          <path transform="translate(50 50)" d={companion(index, 0).eyes} />
        </g>
        <AgentSportsGear index={index} />
        <path className="peek-rays" d="M78 -11l4 -10M89 -4l9 -8M96 5l11 -4" stroke="var(--ink-light)" strokeWidth="4" strokeLinecap="round" />
      </svg>
    </div>
  </div>;
}
