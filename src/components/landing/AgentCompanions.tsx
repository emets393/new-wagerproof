import { useLayoutEffect, useId, useRef } from 'react';
import { AgentSportsGear } from './AgentSportsGear';
import { fitGear, companion } from './agentOutline';

const colors = ['#3983ff', '#ff8129', '#9261ff'];
const clamp = (value: number) => Math.min(1, Math.max(0, value));

export default function AgentCompanions({ paused }: { paused: boolean }) {
  const id = useId().replace(/:/g, '');
  const group = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const root = group.current!;
    const hero = root.closest('.tour-hero')!;
    const title = hero.querySelector('h1');
    const heads = [...root.querySelectorAll('svg')].map((head) => ({
      head,
      body: head.querySelector('.companion-body')!,
      eyes: head.querySelector('.companion-eyes')!,
      hat: head.querySelector('.agent-hat')!,
      x: 0,
      y: 0,
    }));
    let frame = 0,
      last = 0,
      visible = false;
    let cursor: { x: number; y: number } | null = null;
    const point = (e: PointerEvent) => {
      if (e.pointerType === 'mouse') cursor = { x: e.clientX, y: e.clientY };
    };
    const reset = () => {
      cursor = null;
    };

    // Move the same three faces from the headline to the outside of the phones.
    // Measure in stage coordinates so the dialog and the next section stay clear.
    function draw(time: number) {
      frame = 0;
      if (!paused && visible) frame = requestAnimationFrame(draw);
      if (time && time - last < 32) return;
      const dt = Math.min(80, time - last);
      last = time;
      const box = root.getBoundingClientRect();
      const heading = title?.getBoundingClientRect();
      const width = box.width,
        height = box.height;
      const outside = box.left >= 99;
      // The narrow layout has room above and below the two side phones.
      // On wide screens travel to the margins before moving past the phones.
      const travel =
        outside && heading ? clamp((100 - heading.top) / Math.max(225, box.top - heading.top - 70)) : 1;
      const blend = travel * travel * (3 - 2 * travel);
      const sideways = 1 - Math.pow(1 - blend, 4);
      heads.forEach((item, i) => {
        const startX = width / 2 + [-0.37, 0.37, -0.32][i] * Math.min(innerWidth, 1240);
        const startY = heading ? heading.top - box.top + [61, 145, 241][i] : 0;
        const size0 = [91, 81, 68][i];
        const size1 = outside
          ? [81, 74, 58][i]
          : Math.min(width * 0.117, innerWidth <= 800 ? 53 : 61) * [1, 0.94, 0.8][i];
        const size = size0 + (size1 - size0) * blend;
        const side = outside ? -Math.min(74, box.left * 0.45) : width * 0.107;
        const endX = i === 1 ? width - side : side;
        const positions = outside
          ? [0.18, 0.42, 0.81]
          : innerWidth <= 520
            ? [0.085, 0.096, 0.899]
            : innerWidth <= 800
              ? [0.058, 0.063, 0.957]
              : [0.006, 0.006, 1.019];
        const cx = startX + (endX - startX) * sideways,
          cy = startY + (height * positions[i] - startY) * blend;
        const dx = cursor ? cursor.x - box.left - cx : width / 2 - cx;
        const dy = cursor ? cursor.y - box.top - cy : 0;
        const follow = paused || !time ? 1 : 1 - Math.exp(-dt / 175);
        item.x += (Math.tanh(dx / 270) - item.x) * follow;
        item.y += (Math.tanh(dy / 205) - item.y) * follow;
        const phase = paused ? 0 : time / 1190 + i * 2.15;
        const nudge = paused ? 0 : Math.min(7, size * 0.095);
        const x = cx + nudge * (item.x + 0.35 * Math.sin(phase * 0.81));
        const y = cy + nudge * (item.y * 0.66 + 0.87 * Math.sin(phase));
        const angle = [-10, 9, 6][i] + item.x * 3 + Math.sin(phase) * 2;
        const shape = blend * 0.78;
        item.head.style.transform = `translate3d(${x - 50}px,${y - 50}px,0) scale(${size / 100}) rotate(${angle}deg)`;
        const blink = !paused && (time + 1030 * i) % 4350 < 108;
        const face = companion(i, shape, item.x * 21, item.y * 12 - 4, blink ? 1 : 0);
        item.hat.setAttribute('transform', fitGear(i, shape));
        item.body.setAttribute('d', face.body);
        item.eyes.setAttribute('d', face.eyes);
      });
    }
    const layout = () => {
      cancelAnimationFrame(frame);
      draw(0);
    };
    const resize = new ResizeObserver(layout);
    resize.observe(hero);
    resize.observe(root);
    const observer = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      layout();
    });
    observer.observe(hero);
    if (!paused) {
      window.addEventListener('pointermove', point, { passive: true });
      document.documentElement.addEventListener('pointerleave', reset);
      window.addEventListener('blur', reset);
    }
    layout();
    return () => {
      cancelAnimationFrame(frame);
      resize.disconnect();
      observer.disconnect();
      window.removeEventListener('pointermove', point);
      document.documentElement.removeEventListener('pointerleave', reset);
      window.removeEventListener('blur', reset);
    };
  }, [paused]);
  return (
    <div ref={group} className="tour-faces" aria-hidden="true">
      {colors.map((color, i) => (
        <svg key={color} width="100" height="100" viewBox="0 0 100 100">
          <defs>
            <radialGradient id={id + i} cx=".32" cy=".26" r=".8">
              <stop stopColor="white" stopOpacity=".22" />
              <stop offset=".54" stopColor={color} />
              <stop offset="1" stopColor="#040828" stopOpacity=".34" />
            </radialGradient>
          </defs>
          <g className="agent-pose" fill={color} style={{ '--buddy': color } as React.CSSProperties}>
            <g transform="translate(50 50)">
              <path id={id + '-body-' + i} className="companion-body" d={companion(i, 0).body} />
              <use href={`#${id}-body-${i}`} fill={`url(#${id + i})`} />
              <path className="companion-eyes" fill="white" d={companion(i, 0).eyes} />
            </g>
            <AgentSportsGear index={i} />
          </g>
        </svg>
      ))}
    </div>
  );
}
