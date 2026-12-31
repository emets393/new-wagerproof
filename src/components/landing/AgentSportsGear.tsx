import { useId } from "react";
import { fitGear } from "./agentOutline";
import cap from "@/assets/agent-gear/cap.png";
import band from "@/assets/agent-gear/band.png";
import beanie from "@/assets/agent-gear/beanie.png";
import baseball from "@/assets/agent-gear/baseball.png";
import basketball from "@/assets/agent-gear/basketball.png";
import football from "@/assets/agent-gear/football.png";

const uniforms = [
  { sport: "baseball", hat: cap, x: 3, y: -36, width: 101, height: 67 },
  { sport: "basketball", hat: band, x: 2, y: -2, width: 96, height: 31 },
  { sport: "football", hat: beanie, x: 2, y: -46, width: 96, height: 74 },
];

// The hat's parent interpolates with the skull. Its inner group can settle
// independently after a swing, a dribble or a catch.
export function AgentSportsGear({ index }: { index: number }) {
  const id = useId().replace(/:/g, "");
  const { sport, hat, ...bounds } = uniforms[index % uniforms.length];
  return <g className={`sports-kit kit-${sport}`} strokeLinecap="round">
    <defs>
      <radialGradient id={id + "-hand"} cx=".28" cy=".18" r=".84">
        <stop stopColor="white" stopOpacity=".44" />
        <stop offset=".56" stopColor="white" stopOpacity="0" />
        <stop offset="1" stopColor="#061021" stopOpacity=".32" />
      </radialGradient>
      <g id={id + "-grip"}>
        <ellipse rx="10" ry="8" cy="3" fill="#020815" opacity=".4"/>
        <ellipse rx="10" ry="8" fill="var(--buddy)"/>
        <ellipse rx="10" ry="8" fill={`url(#${id}-hand)`}/>
      </g>
    </defs>
    <g className="agent-hat" transform={fitGear(index,0)}>
      <g className="hat-settle">
        <path d="M10 19Q48 10 90 19L87 28Q50 36 13 28Z" fill="#07102c" opacity=".28" />
        <image href={hat} {...bounds} preserveAspectRatio="none"/>
      </g>
    </g>
    {sport === "baseball" && <>
      <defs>
        <linearGradient id={id+"-wood"}>
          <stop stopColor="#683617"/><stop offset=".18" stopColor="#d3853d"/>
          <stop offset=".4" stopColor="#ffe5b2"/><stop offset=".74" stopColor="#e9a563"/><stop offset="1" stopColor="#80421e"/>
        </linearGradient>
      </defs>
      <g className="agent-ball hit-ball"><image href={baseball} x="24" y="57" width="28" height="28"/></g>
      <g className="agent-bat">
        <g transform="translate(86 77) rotate(21)">
          <path d="M-3 12V-7C-3 -27 -9 -43 -9 -67Q-9 -74 0 -74Q9 -74 9 -67C9 -43 3 -27 3 -7V12Z" fill={`url(#${id}-wood)`} stroke="#502916" strokeWidth="1"/>
          <path d="M-4 -69Q-5 -53 -2 -39" fill="none" stroke="#fff1cf" strokeWidth="2"/>
          <path d="M-4 -11H4V13H-4Z" fill="#112b35"/>
          <path d="M-3 -9L3 -6M-3 -3L3 0M-3 3L3 6M-3 9L3 12" stroke="#66f2ae" strokeWidth="2"/>
          <rect x="-6" y="11" width="12" height="5" rx="2" fill="#efb46b"/>
        </g>
        <use href={`#${id}-grip`} transform="translate(85 77) rotate(20)"/>
      </g>
    </>}
    {sport === "basketball" && <>
      <g className="agent-ball court-ball"><image href={basketball} x="56" y="56" width="52" height="52"/></g>
      <use href={`#${id}-grip`} className="court-hand" x="85" y="60"/>
    </>}
    {sport === "football" && <>
      <g className="agent-ball pass-ball">
        <image href={football} x="34" y="58" width="68" height="46" transform="rotate(-22 68 81)"/>
      </g>
      <use href={`#${id}-grip`} className="pass-hand" x="44" y="90"/>
    </>}
  </g>;
}
