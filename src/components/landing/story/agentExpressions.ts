import type { HeadPose } from "./agentHeadGeometry";
const clamp = (v: number) => Math.max(0, Math.min(1, v));
const ease = (v: number, a: number, b: number) => {
  const u = clamp((v - a) / (b - a));
  return u * u * (3 - 2 * u);
};
const wave = (t: number, a: number, b: number) =>
  Math.sin(Math.PI * clamp((t - a) / (b - a)));
export function expressions(root: ShadowRoot) {
  const frames = root.querySelector<SVGGElement>("#specs")!;
  const front = root.querySelector<SVGGElement>("#front")!;
  const arms = root.querySelector<SVGPathElement>("#arms")!;
  const reflection = root.querySelector<SVGPathElement>("#reflection")!;
  const stars = Array.from(root.querySelectorAll<SVGGElement>(".glint"));
  // Front plane through the two eye centers of sprite 7. Project the frame and
  // folding temples separately so the far arm disappears as the agent turns.
  function study(p: HeadPose, t: number) {
    const arrive = ease(t, 9.68, 10.22),
      depart = ease(t, 16.46, 16.94),
      worn = arrive - depart;
    frames.style.display = worn ? "" : "none";
    if (!worn) return;
    const drop =
      -26 * (1 - worn) +
      2.1 * wave(t, 10.18, 10.44) -
      0.65 * wave(t, 10.44, 10.65);
    const rad = Math.PI / 180,
      yaw = p.yaw * rad,
      pitch = p.pitch * rad,
      roll = (p.roll - 9 * (1 - worn)) * rad;
    const c = Math.cos(yaw),
      s = Math.sin(yaw),
      cp = Math.cos(pitch),
      sp = Math.sin(pitch),
      cr = Math.cos(roll),
      sr = Math.sin(roll);
    const project = (x: number, y: number, z: number) => {
      const dx = c * x + s * z,
        dy = cp * (y + drop) + sp * (c * z - s * x);
      return [
        (cr * dx - sr * dy) * (p.scaleX ?? 1),
        (sr * dx + cr * dy) * (p.scaleY ?? 1) + (p.y ?? 0),
      ];
    };
    const point = (x: number, y: number, z: number) =>
      project(x, y, z)
        .map((v) => v.toFixed(2))
        .join(" ");
    const [x, y] = project(0, 0, 31),
      [x1, y1] = project(1, 0, 31),
      [x2, y2] = project(0, 1, 31);
    front.setAttribute(
      "transform",
      "matrix(" + [x1 - x, y1 - y, x2 - x, y2 - y, x, y].join(" ") + ")",
    );
    arms.setAttribute(
      "d",
      [-1, 1]
        .map((k) => {
          const reach = 1 - ease(k * s, 0, 0.39);
          return (
            "M" +
            point(k * 31, -6, 31) +
            " Q" +
            point(k * (31 + 8 * reach), -6, 25) +
            " " +
            point(k * (31 + 16 * reach), -3, 31 - 35 * reach)
          );
        })
        .join(" "),
    );
    const streak = clamp((t - 10.14) / 0.96) * 95 - 50;
    reflection.setAttribute("transform", "translate(" + streak + " 0)");
    frames.style.opacity = String(ease(worn, 0.12, 0.78));
  }
  function celebrate(p: HeadPose, t: number, small: boolean) {
    const age = t - 18.01;
    function burst(
      j: number,
      x: number,
      y: number,
      start: number,
      duration: number,
      scale: number,
    ) {
      const u = clamp((age - start) / duration),
        amount = wave(u, 0, 1);
      const node = stars[j];
      node.style.display = amount > 0.001 ? "" : "none";
      if (amount < 0.001) return;
      node.setAttribute(
        "transform",
        "translate(" +
          x +
          " " +
          (y - 10 * u) +
          ") rotate(" +
          (u * 42 - 21) +
          ") scale(" +
          scale * Math.pow(amount, 0.65) +
          ")",
      );
    }
    burst(0, -48, -24, 0.23, 0.87, 1.05);
    burst(1, -56, -9, 0.36, 0.77, 0.49);
    burst(2, 48, -25, 0.47, 0.89, 0.8);
    burst(3, 43, -39, 1.21, 0.75, 0.53);
    burst(4, -46, -29, 2.1, 0.72, 0.66);
    if (age < 0 || age > 3.9) return;
    const press =
      wave(age, 0, 0.19) +
      0.83 * wave(age, 0.82, 1.01) +
      0.45 * wave(age, 1.42, 1.61);
    const leap = wave(age, 0.19, 0.82),
      skip = wave(age, 1.01, 1.42),
      lift = leap + 0.46 * skip;
    const joy = ease(age, 0.12, 0.36) - ease(age, 2.53, 2.9);
    const look = ease(age, 0, 0.37) - ease(age, 3.33, 3.84);
    const wink = ease(age, 2.97, 3.07) - ease(age, 3.22, 3.4);
    p.yaw = p.yaw * (1 - look) + look * (4 + Math.sin(age * 4.5) * 7);
    p.pitch = p.pitch * (1 - look) + look * (9 * press - 12 * lift - 3);
    p.roll =
      p.roll * (1 - look) +
      look * (-7 - 10 * leap + 18 * skip + 6 * Math.sin(age * 5) - 8 * wink);
    p.y = (p.y ?? 0) + 4.25 * press - (small ? 8 : 13) * lift - 2 * wink;
    p.scaleX = 1 + 0.105 * press - 0.054 * lift;
    p.scaleY = 1 - 0.12 * press + 0.077 * lift;
    p.smile = joy;
    p.eyeGap = 25 + 4 * joy;
    p.blink = 0;
    p.blinkRight = wink;
  }

  return { study, celebrate };
}
