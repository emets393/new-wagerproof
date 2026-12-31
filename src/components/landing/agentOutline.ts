import { headPaths } from "./story/agentHeadGeometry";

const shapes = [1, 3, 0];
export function companion(index: number, amount: number, yaw = 0, pitch = -5, blink = 0) {
  return headPaths(shapes[index], { yaw, pitch, roll: 0, blink }, {
    to: shapes[(index + 1) % shapes.length],
    amount,
  });
}

const fits = [[.77, 1, -6], [.98, 0, 2], [.94, 0, -3]];
export function fitGear(index: number, amount: number) {
  const [width, y, angle] = fits[index % fits.length];
  const [nextWidth, nextY, nextAngle] = fits[(index + 1) % fits.length];
  return `translate(50 ${y + (nextY - y) * amount}) rotate(${angle + (nextAngle - angle) * amount}) scale(${width + (nextWidth - width) * amount} 1) translate(-50 0)`;
}
