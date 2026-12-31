/**
 * TypeScript port of the native head renderer (AgentProjection.swift): an
 * orthographic camera over rounded 3D solids, reduced to one silhouette and two
 * eyes. Units are the native 100-point box, centered on the origin.
 */
export interface HeadPose {
  yaw: number;
  pitch: number;
  roll: number;
  /** 0 open, 1 shut. `blinkRight` lets one eye wink. */
  blink?: number;
  blinkRight?: number;
  /** -1 frown, 1 smile. */
  smile?: number;
  eyeWidth?: number;
  eyeHeight?: number;
  eyeGap?: number;
  y?: number;
  scaleX?: number;
  scaleY?: number;
}

/** The native resting frame, and the one feed rows use so faces look at the pick. */
export const REST_POSE: HeadPose = { yaw: 35, pitch: -15, roll: -19 };
export const GAZE_POSE: HeadPose = { yaw: -30, pitch: -10, roll: 8 };
export const SLEEP_POSE: HeadPose = {
  yaw: 0, pitch: 14, roll: -16, blink: 1, blinkRight: 1, smile: -0.45, eyeWidth: 16, eyeHeight: 5, eyeGap: 30,
};

type Ball = [x: number, y: number, r: number, z?: number];

const SOLIDS: Ball[][] = [
  [[0, 0, 48]],
  [[0, 6, 43], [0, -7, 37], [0, -19, 29], [0, -32, 17]],
  [[-18, 7, 31], [18, 7, 31], [0, -18, 31]],
  Array.from({ length: 8 }, (_, i): Ball => [i & 1 ? -23 : 23, i & 2 ? -23 : 23, 17, i < 4 ? 14 : -14]),
  Array.from({ length: 5 }, (_, i): Ball => [24 * Math.sin(i * Math.PI * 0.4), -24 * Math.cos(i * Math.PI * 0.4), 25]),
  [[-13, 0, 36], [13, 0, 36]],
  [[0, 0, 21], [-15, 0, 21], [15, 0, 21], [0, -15, 21], [0, 15, 21], [-29, 0, 21], [29, 0, 21], [0, -29, 21], [0, 29, 21]],
  [[0, -11, 33], [-15, -6, 27], [15, -6, 27], [-24, 24, 18, 12], [24, 24, 18, 12], [-24, 24, 18, -12], [24, 24, 18, -12]],
];
// Cloud, flower and plus keep their notches. Every other solid is a rounded hull.
const LOBED = new Set([2, 4, 6]);
const EYE_DEPTHS = [47, 41, 30, 31, 25, 34, 22, 32];
const SAMPLES = 80;
const AXES = Array.from({ length: SAMPLES }, (_, i) => {
  const a = (2 * Math.PI * i) / SAMPLES;
  return [Math.cos(a), Math.sin(a)] as const;
});
const RIM = Array.from({ length: 24 }, (_, i) => {
  const a = ((i + 0.5) * Math.PI) / 12;
  return [Math.cos(a), Math.sin(a)] as const;
});
const EYE = { width: 10.4, height: 22, gap: 25 };

export const HEAD_SHAPES = SOLIDS.length;

const clampUnit = (value: number) => Math.min(1, Math.max(-1, value));

function outline(index: number, project: (x: number, y: number, z: number) => [number, number]): number[] {
  if (index === 0) return AXES.map(() => 48);
  const balls = SOLIDS[index].map(([x, y, r, z = 0]) => [...project(x, y, z), r]);
  if (LOBED.has(index)) {
    return AXES.map(([vx, vy]) => balls.reduce((far, [x, y, r]) => {
      const d = x * vy - y * vx;
      const chord = r * r - d * d;
      return chord >= 0 ? Math.max(far, x * vx + y * vy + Math.sqrt(chord)) : far;
    }, 0));
  }
  const support = AXES.map(([vx, vy]) => balls.reduce((most, [x, y, r]) => Math.max(most, x * vx + y * vy + r), 0));
  return support.map((own, i) => {
    let r = own;
    for (let j = 1; j < SAMPLES / 5; j += 1) {
      r = Math.min(r, Math.min(support[(i + j) % SAMPLES], support[(i - j + SAMPLES) % SAMPLES]) / AXES[j][0]);
    }
    return r;
  });
}

const toPath = (points: Array<[number, number]>) =>
  `M${points.map(([x, y]) => `${x.toFixed(1)} ${y.toFixed(1)}`).join('L')}Z`;

type Point = [number, number];

function camera(pose: HeadPose) {
  const rad = Math.PI / 180;
  const cy = Math.cos(pose.yaw * rad), sy = Math.sin(pose.yaw * rad);
  const cp = Math.cos(pose.pitch * rad), sp = Math.sin(pose.pitch * rad);
  const cr = Math.cos(pose.roll * rad), sr = Math.sin(pose.roll * rad);
  const { scaleX = 1, scaleY = 1, y: dy = 0 } = pose;
  const project = (x: number, y: number, z: number): Point => [cy * x + sy * z, cp * y + sp * (cy * z - sy * x)];
  const place = ([x, y]: Point): Point => [(cr * x - sr * y) * scaleX, (sr * x + cr * y) * scaleY + dy];
  return { cy, sy, cp, sp, project, place };
}

// Blend corresponding radial samples so changes of shape keep the same camera and gaze.
export function headPaths(shape: number, pose: HeadPose, morph?: { to: number; amount: number }): { body: string; eyes: string } {
  const index = SOLIDS[shape] ? shape : 0;
  const { cy, sy, cp, sp, project, place } = camera(pose);
  const dest = morph && SOLIDS[morph.to] ? morph.to : index;
  const amount = morph ? Math.max(0, Math.min(1, morph.amount)) : 0;
  const radii = outline(amount === 1 ? dest : index, project);
  if (amount > 0 && amount < 1) {
    const next = outline(dest, project);
    for (let i = 0; i < radii.length; i++) radii[i] += (next[i] - radii[i]) * amount;
  }
  const body = toPath(AXES.map(([x, y], i) => place([x * radii[i], y * radii[i]])));

  const depth = EYE_DEPTHS[index] + (EYE_DEPTHS[dest] - EYE_DEPTHS[index]) * amount;
  const spacing = index === 6 ? 0.8 : 1;
  const { smile = 0, eyeWidth = EYE.width, eyeHeight = EYE.height, eyeGap = EYE.gap } = pose;
  const eyes = [-1, 1].map((side) => {
    const blink = (side < 0 ? pose.blink : pose.blinkRight ?? pose.blink) ?? 0;
    const width = eyeWidth + (21 - eyeWidth) * Math.abs(smile);
    const height = eyeHeight + (8 - eyeHeight) * Math.abs(smile);
    const w = width / 2;
    const h = (height + (1.8 - height) * blink) / 2;
    const radius = Math.min(w, h);
    const points: Point[] = [];
    for (const [vx, vy] of RIM) {
      const u = vx * radius + clampUnit(vx * 3.4) * (w - radius);
      const arch = Math.min(1, Math.abs(u) / (w * 0.78));
      const x = side * eyeGap * 0.5 * spacing + u;
      const y = vy * radius + clampUnit(vy * 3.4) * (h - radius) + (arch * arch - 0.5) * 7 * smile * (1 - blink);
      const z = Math.sqrt(Math.max(0, 2209 - x * x - y * y));
      // The far eye crosses the horizon before its partner.
      if (cp * ((cy * z * 47) / depth - sy * x) - sp * y < 0) continue;
      points.push(place(project(x, y, (z * depth) / 47)));
    }
    return points.length > 2 ? toPath(points) : '';
  }).join('');
  return { body, eyes };
}

/** Seat height, ring radii, crown height and surface slope, in the same order as SOLIDS. */
const CROWN_FITS = [
  [-36, 31.7, 31.7, 25, 1.1], [-34, 25.5, 25.5, 23, 0.87], [-36, 25.2, 25.2, 23, 0.71], [-35.5, 31, 24.5, 23, 1.2],
  [-36, 22, 22, 22, 0.55], [-29, 30, 21.3, 23, 1.2], [-38, 19.2, 19.2, 21.5, 0.47], [-35, 23, 22.5, 23, 1.1],
];
const METALS: Record<number, { light: string; base: string; shade: string; deep: string; gem?: string }> = {
  1: { light: '#fff0a6', base: '#f5b921', shade: '#b87408', deep: '#7a4705', gem: '#e5484d' },
  2: { light: '#ffffff', base: '#becad8', shade: '#7f8da0', deep: '#4a5668', gem: '#4f8df7' },
  3: { light: '#ffd3ac', base: '#cf8248', shade: '#8e4c24', deep: '#5b2e14', gem: '#2fb588' },
};
const POINT_ARC = (2 * Math.PI) / 5;

export const crownStops = (rank: number, tint: string) => {
  const metal = METALS[rank] ?? {
    light: `color-mix(in srgb, ${tint} 38%, white)`, base: `color-mix(in srgb, ${tint} 72%, white)`,
    shade: `color-mix(in srgb, ${tint} 78%, black)`, deep: `color-mix(in srgb, ${tint} 52%, black)`,
  };
  return { ...metal, stops: [[0, metal.shade], [0.14, metal.base], [0.34, metal.light], [0.56, metal.base], [0.86, metal.shade]] as Array<[number, string]> };
};

/**
 * Port of AgentCrown: a ring seated on the head in 3D, so it turns with the
 * face and its far side passes behind. Returns SVG markup for each layer.
 */
export function crownLayers(shape: number, pose: HeadPose, rank: number, tint: string, sheenId: string): { back: string; front: string } {
  const [seat, rx, rz, fullHeight, lift] = CROWN_FITS[shape] ?? CROWN_FITS[0];
  const metal = crownStops(rank, tint);
  const height = fullHeight * (metal.gem ? 1 : 0.62);
  const band = height * (metal.gem ? 0.34 : 0.4);
  const { cy, sy, cp, sp, project, place } = camera(pose);
  const turn = Math.atan2(sy * rz, cy * rx);
  const restYaw = (REST_POSE.yaw * Math.PI) / 180;
  const origin = turn - Math.atan2(Math.sin(restYaw) * rz, Math.cos(restYaw) * rx);
  const point = (angle: number, rise: number): Point => {
    const a = angle - turn;
    const spread = 1 + (0.1 * rise) / height;
    return place(project(rx * Math.sin(a) * spread, seat - rise, rz * Math.cos(a) * spread));
  };
  const top = (angle: number) => {
    const k = (angle - origin) / POINT_ARC;
    return band + (height - band) * Math.pow(Math.max(0, 1 - 2 * Math.abs(k - Math.round(k))), 1.35) + 0.06 * height;
  };
  const near = Math.min(Math.acos(clampUnit((-sp * lift) / (Math.abs(cp) < 0.001 ? 0.001 : cp))), Math.PI / 2);
  const far = Math.max(Math.acos(clampUnit((-sp * lift) / (Math.abs(cp) < 0.001 ? 0.001 : cp))), Math.PI / 2);
  const layers = { back: '', front: '' };
  const arcs = [[near, far], [-far, -near], [far, 2 * Math.PI - far], [-near, near]]
    .filter(([from, to]) => to - from > 0.001)
    .map(([from, to]) => {
      const facing = cp * Math.cos((from + to) / 2);
      return { from, to, outer: facing > 0, front: facing + sp * lift > 0 };
    })
    // Inner walls first. The near wall always covers them.
    .sort((a, b) => Number(a.outer) - Number(b.outer));
  for (const arc of arcs) {
    const steps = Math.max(2, Math.ceil((arc.to - arc.from) / (POINT_ARC / 8)));
    const angles = Array.from({ length: steps + 1 }, (_, i) => arc.from + ((arc.to - arc.from) * i) / steps);
    const base = angles.map((angle) => point(angle, 0));
    const rim = angles.map((angle) => point(angle, top(angle)));
    const shell = toPath([...base, ...rim.reverse()]);
    let markup = `<path d="${shell}" fill="${arc.outer ? `url(#${sheenId})` : metal.deep}" stroke="${metal.deep}" stroke-width="1.5" stroke-linejoin="round"/>`;
    if (arc.outer) {
      const groove = angles.map((angle) => point(angle, band));
      markup += `<path d="${toPath(groove).slice(0, -1)}" fill="none" stroke="${metal.deep}" stroke-opacity=".5" stroke-width="1.3"/>`;
    }
    if (metal.gem) {
      const first = Math.ceil((arc.from - origin) / POINT_ARC);
      for (let k = first; origin + k * POINT_ARC < arc.to; k += 1) {
        const tip = origin + k * POINT_ARC;
        const [bx, by] = point(tip, height * 1.06 + 1.5);
        markup += `<circle cx="${bx.toFixed(1)}" cy="${by.toFixed(1)}" r="3.2" fill="${arc.outer ? metal.base : metal.shade}" stroke="${metal.deep}" stroke-width=".9"/>`;
        const half = 2.9 * cp * Math.cos(tip);
        if (arc.outer && arc.front && half > 0.35) {
          const [cx, gy] = point(tip, band * 0.5);
          markup += `<path d="M${cx} ${gy - 2.9}L${cx + half} ${gy}L${cx} ${gy + 2.9}L${cx - half} ${gy}Z" fill="${metal.gem}"/>`;
        }
      }
    }
    layers[arc.front ? 'front' : 'back'] += markup;
  }
  return layers;
}

const ease = (t: number, low = 0, high = 1) => {
  const a = Math.min(1, Math.max(0, (t - low) / (high - low)));
  return a * a * (3 - 2 * a);
};
const hold = (t: number, start: number, end: number, edge: number) => ease(t, start, start + edge) - ease(t, end, end + edge);
const blinkAt = (t: number, start: number) => ease(t, start, start + 0.093) - ease(t, start + 0.153, start + 0.276);

/** AgentChoreography.pickGaze: read the row at different heights, then glance back at the reader now and then. */
function gazePose(time: number, seed: number): HeadPose {
  const clock = time * (0.93 + (seed % 17) * 0.009) + (seed % 149) * 0.117;
  const beat = Math.floor(clock / 5.6);
  const t = clock - beat * 5.6;
  const scan = hold(t, 0.32, 1.72, 0.46);
  const lower = hold(t, 2.06, 3.66, 0.48);
  const glance = (beat + seed) % 3 === 0;
  const reader = glance ? hold(t, 3.42, 4.88, 0.42) : 0;
  const tilt = Math.sin(clock * 1.7);
  const blink = blinkAt(t, 0.69 + ((seed + beat * 7) % 19) * 0.13);
  const pose: HeadPose = {
    yaw: GAZE_POSE.yaw + 2.4 * tilt + 31 * reader,
    pitch: GAZE_POSE.pitch - 12 * scan + 23 * lower + 10 * reader,
    roll: GAZE_POSE.roll + 2 * tilt - 4 * lower - 8 * reader,
    y: 1.55 * Math.sin(clock * 2) + 1.3 * lower,
    blink, blinkRight: blink, smile: 0,
  };
  if (glance) {
    const expression = hold(t, 3.95, 4.53, 0.21);
    const kind = (seed + Math.floor(beat / 3)) % 3;
    if (kind === 0) pose.smile = expression;
    else if (kind === 1) pose.blinkRight = Math.max(blink, hold(t, 4.02, 4.26, 0.13));
    else { pose.eyeHeight = EYE.height + 5 * expression; pose.roll -= 8 * expression; }
  }
  return pose;
}

/** AgentChoreography.idle: long quiet holds, with an occasional look around, smile or wink on a large face. */
function idlePose(time: number, seed: number, compact: boolean): HeadPose {
  const clock = time * (0.91 + (seed % 13) * 0.011) + (seed % 101) * 0.37;
  const beat = Math.floor(clock / 6.8);
  const t = clock - beat * 6.8;
  const choice = (beat * 17 + seed * 7 + Math.floor(beat / 9) * 5) % 13;
  const sway = Math.sin(clock * 0.84);
  const breath = Math.sin(clock * 1.42);
  const blink = Math.max(blinkAt(t, 1.1 + (choice % 6) * 0.53), blinkAt(t, 5.83));
  const pose: HeadPose = {
    yaw: REST_POSE.yaw + 3.2 * sway,
    pitch: REST_POSE.pitch + 2.4 * Math.sin(clock * 1.13),
    roll: REST_POSE.roll + 2.7 * Math.cos(clock * 0.96),
    y: (compact ? 0.55 : 1) * 1.67 * breath,
    scaleX: 1 + 0.008 * breath, scaleY: 1 - 0.011 * breath,
    blink, blinkRight: blink, smile: 0, eyeHeight: EYE.height,
  };
  if (compact) {
    const slow = clock % 28.4;
    const glance = hold(slow, 13.92, 24.96, 0.96);
    pose.yaw -= 54 * glance; pose.pitch += 16 * glance; pose.roll += 29 * glance; pose.eyeHeight! += 5 * glance;
  } else if (choice < 7) {
    pose.yaw -= 4 * hold(t, 1.37, 3.8, 0.82);
  } else {
    const lean = hold(t, 1.15, 4.12, 0.44);
    const expression = hold(t, 1.62, 3.37, 0.22);
    pose.yaw -= (choice < 11 ? 38 : 50) * lean; pose.pitch += 25 * lean; pose.roll += 28 * lean;
    if (choice === 8) pose.smile = expression;
    if (choice === 10) pose.blinkRight = Math.max(blink, hold(t, 2.16, 2.72, 0.11));
  }
  return pose;
}

export type HeadMood = 'rest' | 'gaze' | 'sleep';

export function livePose(mood: HeadMood, seconds: number, seed: number, compact = false): HeadPose {
  if (mood === 'gaze') return gazePose(seconds, seed);
  if (mood === 'rest') return idlePose(seconds, seed, compact);
  const sway = Math.sin(seconds * 0.9 + seed);
  return { ...SLEEP_POSE, pitch: 14 + 3 * sway, y: 3 * sway, scaleY: 1 + 0.02 * sway };
}

export const REACTION_SECONDS = 1.5;

/** What a tapped face does. The three take turns, so repeat taps don't look canned. */
export function reactionPose(base: HeadPose, age: number, kind: number): HeadPose {
  const u = Math.min(1, Math.max(0, (age - 0.06) / 0.53));
  const arc = 4 * u * (1 - u);
  const press = ease(age, 0, 0.06) - ease(age, 0.59, 0.66) - arc;
  const mood = hold(age, 0.1, 1.1, 0.22);
  return {
    ...base,
    y: (base.y ?? 0) + 4 * press - 13 * arc,
    scaleX: 1 + 0.07 * press - 0.04 * arc,
    scaleY: 1 + 0.06 * arc - 0.09 * press,
    yaw: base.yaw * (1 - mood) + (kind % 3 === 2 ? 360 * ease(age, 0.05, 0.75) : 0),
    pitch: base.pitch * (1 - mood),
    roll: base.roll * (1 - mood) - 9 * mood,
    smile: kind % 3 === 1 ? 0 : mood,
    blinkRight: kind % 3 === 1 ? mood : 0,
    blink: 0,
  };
}
