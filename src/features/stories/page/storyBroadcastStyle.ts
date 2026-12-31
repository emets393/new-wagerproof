// The art changes aspect ratio at phone widths. Text, team logos and odds stay
// live in the document so the same page can render any matchup without a screenshot job.
export const BROADCAST_STYLE = `
@font-face{font-family:Barlow;src:url(/story-art/barlow.woff2) format("woff2");font-weight:800;font-display:swap}
@font-face{font-family:BarlowCondensed;src:url(/story-art/condensed.woff2) format("woff2");font-weight:800;font-display:swap}
.broadcast{
  container-type:inline-size;isolation:isolate;position:relative;overflow:hidden;aspect-ratio:16/9;
  margin:clamp(22px,3vw,34px) auto 0;border-radius:clamp(16px,2.4vw,26px);box-shadow:0 12px 35px #0d2a4015;
  background:#071b2c;color:white;font:800 14px/1 Barlow,system-ui,sans-serif;text-transform:uppercase;text-align:center;
}
.broadcast .venue,.split,.split:before,.split:after,.side,.divider{position:absolute;inset:0}
.broadcast .venue{width:100%;height:100%;object-fit:cover;object-position:50% 45%}
.split{background:linear-gradient(#03112196,transparent 37%,#010715b5),repeating-linear-gradient(99deg,transparent 0 1.8cqw,#fff2 1.86cqw,transparent 1.94cqw)}
.split:before,.split:after{content:"";opacity:.65}
.split:before{background:linear-gradient(112deg,#06121f61,var(--away) 88%);background-color:var(--away);clip-path:polygon(0 0,54% 0,46% 100%,0 100%)}
.split:after{background:linear-gradient(112deg,var(--home) 12%,#06121f61);background-color:var(--home);clip-path:polygon(54% 0,100% 0,100% 100%,46% 100%)}
.side{width:50%;padding:10cqw 3.5% 0;display:flex;flex-direction:column;align-items:center;text-shadow:0 .22cqw .8cqw #000a}
.side.home{left:50%}
.side img,.side .monogram{flex:none;width:25cqw;height:25cqw;object-fit:contain;filter:drop-shadow(0 .6cqw .7cqw #0009) drop-shadow(0 0 .2cqw #fff9)}
.side .monogram{display:grid;white-space:nowrap;place-items:center;border-radius:50%;background:#04132370;border:.3cqw solid #fffc;font:800 7cqw BarlowCondensed,sans-serif}
.side>span:not(.monogram){font-size:1.75cqw;letter-spacing:.25cqw;margin-top:.8cqw}
.side strong{font:800 8cqw/.94 BarlowCondensed,Impact,sans-serif;letter-spacing:-.12cqw;margin-top:.32cqw;max-width:100%;text-wrap:balance}
.side.medium strong{font-size:5.35cqw}
.side.long strong{font-size:4.2cqw;line-height:1}
.divider{left:49.92%;width:.16%;transform:skew(-8.1deg);background:linear-gradient(transparent,#fff,#b2ebff,transparent);box-shadow:0 0 2cqw #eaffff}
.at-tag,.baseline,.place,.network{position:absolute;display:flex;align-items:center;justify-content:center}
.at-tag{width:6%;left:47%;height:14%;top:43%;font:800 2.35cqw BarlowCondensed,sans-serif;clip-path:polygon(26% 0,100% 0,74% 100%,0 100%);background:linear-gradient(#f3f8fd,#536476 10%,#bcc7d2 50%,#526370 90%,white)}
.at-tag:before{content:"";position:absolute;inset:.27cqw;clip-path:inherit;background:linear-gradient(110deg,#020e1a,#1d2a3b 60%,#040814)}
.at-tag span{transform:skew(-7deg)}
.network{top:2.65cqw;right:4cqw;font:700 2.35cqw/1 system-ui,sans-serif;letter-spacing:-.105cqw;text-transform:none;filter:drop-shadow(0 .2cqw .6cqw #05142470)}
.network span{color:#30dc74}.network img{width:3.55cqw;margin-right:.5cqw}
.place{left:4cqw;top:3.25cqw;background:#051829e8;max-width:46%;padding:.85cqw 1.9cqw .85cqw 1.35cqw;font-size:1.3cqw;letter-spacing:.13cqw;clip-path:polygon(0 0,100% 0,95% 100%,0 100%);border-left:.4cqw solid #5affad}
.place svg{height:1.42cqw;fill:#71ffb0;margin-right:.65cqw;flex:none}
.baseline{left:23%;width:54%;min-height:7.8%;bottom:3.7%;font-size:1.46cqw;letter-spacing:.1cqw;padding:.35cqw 4cqw;clip-path:polygon(3% 0,100% 0,97% 100%,0% 100%);background:linear-gradient(#00060b,#112033);border-bottom:.25cqw solid #51ef9a}
.baseline i{width:.44em;height:.44em;flex:none;border-radius:50%;background:#65ffab;margin:0 1.3cqw}
@media(max-width:540px){
  .broadcast{aspect-ratio:1.1}
  .network{top:4.05cqw;right:4.5cqw;font-size:3.35cqw}.network img{width:5.35cqw;margin-right:.8cqw}
  .place{font-size:2.6cqw;top:4.5cqw;padding:1.35cqw 3cqw 1.35cqw 1.9cqw}.place svg{height:2.6cqw;margin-right:1.1cqw}
  .side{padding-top:21cqw}
  .side img,.side .monogram{width:34cqw;height:34cqw;margin-bottom:1.2cqw}
  .side>span:not(.monogram){font-size:2.65cqw}
  .side strong{font-size:10cqw}.side.medium strong{font-size:6.5cqw}.side.long strong{font-size:5.15cqw}
  .baseline{width:80%;left:10%;font-size:2.85cqw;bottom:7%}
  .divider{transform:skew(-5.05deg)}.at-tag{width:9%;left:45.5%;font-size:3.7cqw;height:12%;top:44%}
}
.ticket{
  container-type:inline-size;color:#0f172a;max-width:720px;margin:clamp(18px,3vw,30px) auto 0;
  border:1px solid #e2e8f0;background:#fff;border-radius:18px;padding:clamp(12px,2.2vw,20px);
  box-shadow:0 3px 12px #0f172a06;font-variant-numeric:tabular-nums;
}
.home-row{display:flex;align-items:center;gap:clamp(9px,3cqw,18px);margin:1px 3px}
.selection{flex:1;min-width:0}
.pick-line{display:flex;align-items:baseline;gap:6px;font-size:clamp(16px,3.3cqw,21px);letter-spacing:-.025em;line-height:1.25}
.pick-line strong{font-weight:650;min-width:0;text-wrap:pretty}
.market{flex:none;text-align:center;color:#1966d7;font-size:.88em;font-weight:700;line-height:1.25;min-width:1.8em;padding:0 .2em;border:1px solid #3b82f647;border-radius:5px;background:#3b82f623}
.market.amber{background:#fef3d8;color:#995200;border-color:#fcd895}
.market.green{background:#def8e8;color:#087748;border-color:#98dfbf}
.market.purple{background:#f3e9ff;color:#7635bd;border-color:#d8baf7;font-size:.75em}
.cost{margin-left:auto;white-space:nowrap;font-weight:540;letter-spacing:-.015em}
.details,.reason{font-size:clamp(12px,2.5cqw,14px);color:#475569;line-height:1.35}
.details{margin-top:3px}.reason{margin-top:6px}.reason b{color:#087748;font-weight:620;margin-right:4px}
.pair{position:relative;flex:none;font-size:clamp(30px,7.5cqw,42px);width:1.333em;height:1.667em}
.pair>span{position:absolute;display:grid;place-items:center;width:1em;height:1em;padding:.12em;border-radius:50%;box-shadow:0 0 0 1.25px white,0 1px 4px #0002;background:linear-gradient(135deg,var(--away),var(--away-accent))}
.pair>.home{bottom:0;right:0;background:linear-gradient(135deg,var(--home),var(--home-accent))}
.pair img{width:100%;height:100%;object-fit:contain}.pair .monogram{white-space:nowrap;font:.32em BarlowCondensed,sans-serif;color:white;font-weight:800;text-shadow:0 1px 2px #000}
.pair .portrait{width:1.28em;height:1.28em;background:#e5ebf2;overflow:hidden;padding:0;top:.14em}
.portrait img{object-fit:cover}.portrait b{font-size:.44em;color:#465366}
.pair .portrait+span{width:.73em;height:.73em;bottom:0;right:0;padding:.07em}
.agreement,.agents,.flag{display:flex;align-items:center}
.agreement{margin-top:14px;gap:clamp(6px,1.5cqw,10px);background:#10b9811e;border:1px solid #10b98155;border-radius:12px;padding:clamp(6px,1.4cqw,10px) clamp(8px,2cqw,12px);font-size:clamp(11px,2.4cqw,14px);color:#04734e;font-weight:600}
.agents{flex:none}.agents svg,.agents span{background:#fff;border-radius:50%;width:clamp(20px,5cqw,28px);height:auto;box-shadow:0 0 0 1px #fff}
.agents>:not(:first-child){margin-left:-6px}
.agents span{width:auto;display:grid;place-items:center;height:clamp(20px,5cqw,28px);font-size:.78em;font-weight:700;padding:0 5px 0 7px;background:#f1f5f9;color:#475569;border-radius:20px}
.claim strong{font-weight:800;text-transform:uppercase}
.flag{white-space:nowrap;flex:none;margin-left:auto;font-size:clamp(9px,1.9cqw,11px);background:#047957;color:white;gap:4px;padding:5px 7px;font-weight:800;letter-spacing:.05em;border-radius:6px;line-height:1.1;text-transform:uppercase}
.flag:before{content:'';width:5px;height:5px;background:white;border-radius:50%}
@container(max-width:360px){.claim strong{display:block}.flag{padding:5px;letter-spacing:.02em}.agreement{gap:6px}}
@container(max-width:284px){.agreement{display:grid;grid-template-columns:1fr auto;gap:7px}.claim{grid-column:1/-1;grid-row:2;font-size:12px}.claim strong{display:inline}.reason b{display:block}}
`;
