// In-memory camera math. Both native clients run this in a separate worker with no library.
type Point = { x: number; y: number };
type Face = Point & { value: number; labelY: number };
type Plane = { image: (p: Point) => Point | undefined; ground: (p: Point) => Point | undefined };
const cross = (a: Point, b: Point, p: Point) =>
  (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);
const distance = (a: Point, b: Point) => Math.hypot(a.x - b.x, a.y - b.y);
function visible(p: Point | undefined): p is Point {
  return !!p && p.x >= 0 && p.x <= 1 && p.y >= 0 && p.y <= 1 && Number.isFinite(p.x + p.y);
}

// A4 corners are ordered around the page, beginning with a 21 cm edge.
// Perspective division is essential: a ruler in screen pixels would change with tilt.
function plane(corners: Point[], frameAspect: number): Plane | undefined {
  if (corners.length !== 4 || !corners.every(visible)) return;
  const [a, b, c, d] = corners as [Point, Point, Point, Point];
  const turns = [cross(a, b, c), cross(b, c, d), cross(c, d, a), cross(d, a, b)];
  if (!turns.every((v) => v > 0.006) && !turns.every((v) => v < -0.006)) return;
  // Compare edges in image space. Normalized coordinates alone stretch a landscape frame.
  const length = (p: Point, q: Point) => Math.hypot((p.x - q.x) * frameAspect, p.y - q.y);
  const across = length(a, b),
    opposite = length(c, d),
    left = length(a, d),
    right = length(b, c);
  const aspect = (left + right) / (across + opposite);
  if (
    aspect < 1.12 ||
    aspect > 2.15 ||
    Math.min(across, opposite) < Math.max(across, opposite) * 0.45 ||
    Math.min(left, right) < Math.max(left, right) * 0.45
  )
    return;
  const dx = a.x - b.x + c.x - d.x,
    dy = a.y - b.y + c.y - d.y;
  const den = cross(c, b, d);
  const g = (dx * (d.y - c.y) - dy * (d.x - c.x)) / den;
  const h = (dy * (b.x - c.x) - dx * (b.y - c.y)) / den;
  const sx = b.x * (g + 1) - a.x,
    sy = b.y * (g + 1) - a.y;
  const tx = d.x * (h + 1) - a.x,
    ty = d.y * (h + 1) - a.y;
  return {
    image(p) {
      const u = p.x / 21,
        v = p.y / 29.7;
      const z = g * u + h * v + 1;
      if (z <= 0) return;
      return { x: (sx * u + tx * v + a.x) / z, y: (sy * u + ty * v + a.y) / z };
    },
    ground({ x, y }) {
      const l = sx - g * x,
        m = sy - g * y,
        n = tx - h * x,
        o = ty - h * y;
      const z = l * o - m * n;
      const u = ((x - a.x) * o - (y - a.y) * n) / z;
      const v = ((y - a.y) * l - (x - a.x) * m) / z;
      // The inverse also maps points beyond the horizon to finite ground coordinates.
      if (g * u + h * v + 1 <= 0) return;
      return { x: 21 * u, y: 29.7 * v };
    },
  };
}

const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const codes = new Int16Array(128).fill(-1);
for (let i = 0; i < alphabet.length; i++) codes[alphabet.charCodeAt(i)] = i;

// QuickJS and JavaScriptCore both run without browser APIs such as atob.
function pixels(text: string, count: number) {
  if (typeof text !== 'string' || text.length !== Math.ceil(count / 3) * 4) return;
  // The binary mask becomes the component label map in scan(), without a second allocation.
  const bytes = new Uint32Array(count);
  const hist = new Uint32Array(256);
  let n = 0,
    buffer = 0,
    bits = 0;
  for (let i = 0; i < text.length && n < count; i++) {
    const value = codes[text.charCodeAt(i)];
    if (value === undefined || value < 0) return;
    buffer = (buffer << 6) | value;
    bits += 6;
    if (bits < 8) continue;
    bits -= 8;
    const v = (buffer >> bits) & 255;
    bytes[n++] = v;
    hist[v] = hist[v]! + 1;
  }
  let min = 0,
    max = 255,
    sum = 0;
  while (!hist[min]) min++;
  while (!hist[max]) max--;
  if (max - min < 45) return;
  for (let i = min; i <= max; i++) sum += i * hist[i]!;
  let left = 0,
    mass = 0,
    best = 0,
    threshold = 0;
  // Maximize between-class variance to tolerate changing exposure.
  for (let i = min; i < max; i++) {
    left += hist[i]!;
    mass += i * hist[i]!;
    const variance = left * (count - left) * (mass / left - (sum - mass) / (count - left)) ** 2;
    if (variance > best) {
      best = variance;
      threshold = i;
    }
  }
  for (let i = 0; i < count; i++) bytes[i] = bytes[i]! > threshold ? 1 : 0;
  return bytes;
}

type Region = {
  x: number;
  y: number;
  right: number;
  bottom: number;
  area: number;
  tone: number;
  pips: (Point & { area: number })[];
};

// Standard faces remain centrally symmetric under rotation. Ignore arbitrary holes and
// clusters, allowing for small variations in perspective, lighting and pip size.
function matchesFace({ pips, x, y, right, bottom }: Region) {
  if (!pips.length || pips.length > 6) return false;
  const center = { x: (x + right) / 2, y: (y + bottom) / 2 };
  const side = Math.min(right - x, bottom - y);
  const sizes = pips.map((p) => p.area);
  if (Math.max(...sizes) > Math.min(...sizes) * 3) return false;
  const outer = pips.filter((p) => distance(p, center) > side * 0.115);
  if (outer.length !== pips.length - (pips.length % 2)) return false;
  if (
    outer.length >= 4 &&
    !outer.some((p) => outer.some((q) => Math.abs(cross(center, p, q)) > side * side * 0.04))
  )
    return false;
  return outer.every((p) => {
    const reflected = { x: 2 * center.x - p.x, y: 2 * center.y - p.y };
    return outer.some((q) => q !== p && distance(q, reflected) < side * 0.14);
  });
}

function scan(width: number, height: number, raw: string, dice: boolean) {
  const count = width * height;
  const faces: Face[] = [];
  let paper: Point[] = [];
  if (
    !Number.isInteger(width) ||
    !Number.isInteger(height) ||
    width < 24 ||
    height < 24 ||
    count > 180000
  )
    return { faces, paper };
  const mask = pixels(raw, count);
  if (!mask) return { faces, paper };
  const queue = new Int32Array(count);
  const regions = new Map<number, Region>();
  let best = 0;
  for (let origin = 0; origin < count; origin++) {
    const tone = mask[origin]!;
    if (tone > 1 || (!dice && !tone)) continue;
    const id = origin + 2;
    let x = width,
      y = height,
      right = 0,
      bottom = 0,
      boundary = 0,
      area = 1;
    mask[origin] = id;
    queue[0] = origin;
    const visit = (index: number) => {
      if (mask[index] === tone) {
        mask[index] = id;
        queue[area++] = index;
      }
    };
    for (let i = 0; i < area; i++) {
      const pos = queue[i]!;
      const u = pos % width,
        v = (pos / width) | 0;
      x = Math.min(x, u);
      y = Math.min(y, v);
      right = Math.max(right, u);
      bottom = Math.max(bottom, v);
      if (u) visit(pos - 1);
      if (u + 1 < width) visit(pos + 1);
      if (v) visit(pos - width);
      if (v + 1 < height) visit(pos + width);
      // Only a row endpoint can be a corner. Reuse the consumed queue prefix for
      // these pixels so the diagonal searches skip the solid interior of the page.
      if (!dice && (!mask[pos - 1] || !mask[pos + 1])) queue[boundary++] = pos;
    }
    if (!x || !y || right === width - 1 || bottom === height - 1 || area < 4) continue;
    const w = right - x + 1,
      h = bottom - y + 1;
    if (dice) {
      const die = regions.get(mask[origin - width]!);
      if (
        die &&
        die.tone !== tone &&
        x > die.x &&
        right < die.right &&
        y > die.y &&
        bottom < die.bottom &&
        w / h > 0.46 &&
        h / w > 0.46 &&
        area >= w * h * 0.42 &&
        area / die.area >= 0.005 &&
        area / die.area < 0.16
      )
        die.pips.push({ x: (x + right) / 2, y: (y + bottom) / 2, area });
      if (
        Math.min(w, h) >= 16 &&
        w / h > 0.64 &&
        h / w > 0.64 &&
        area / (w * h) >= 0.35 &&
        area / count < 0.65 &&
        !die
      ) {
        regions.set(id, { x, y, right, bottom, area, tone, pips: [] });
      }
    } else if (area > best && area > count * 0.018 && Math.min(w, h) > 24) {
      const candidate = rectangle(queue, boundary, area, width, height);
      if (candidate) {
        paper = candidate;
        best = area;
      }
    }
  }
  for (const die of regions.values()) {
    if (matchesFace(die))
      faces.push({
        x: (die.x + die.right + 1) / (2 * width),
        y: (die.y + die.bottom + 1) / (2 * height),
        // Keep the correction number off the center pip when reviewing a roll.
        labelY:
          die.y >= height * 0.12
            ? die.y / height - 0.06
            : Math.min(0.94, (die.bottom + 1) / height + 0.06),
        value: die.pips.length,
      });
  }
  faces.sort((a, b) => a.x - b.x || a.y - b.y);
  return { faces, paper };
}

// Find a diagonal, then the two opposite extrema perpendicular to it.
function rectangle(queue: Int32Array, size: number, area: number, width: number, height: number) {
  const point = (index: number) => ({
    x: (index % width) + 0.5,
    y: Math.floor(index / width) + 0.5,
  });
  const farthest = (p: Point) => {
    let best = -1,
      index = 0;
    for (let i = 0; i < size; i++) {
      const q = queue[i]!;
      const value = ((q % width) + 0.5 - p.x) ** 2 + (Math.floor(q / width) + 0.5 - p.y) ** 2;
      if (value > best) {
        index = q;
        best = value;
      }
    }
    return point(index);
  };
  const a = farthest(point(queue[0]!)),
    c = farthest(a);
  let b = a,
    d = c,
    low = 0,
    high = 0;
  for (let i = 0; i < size; i++) {
    const p = point(queue[i]!);
    const v = cross(a, c, p);
    if (v < low) {
      low = v;
      b = p;
    }
    if (v > high) {
      high = v;
      d = p;
    }
  }
  const ratio = (high - low) / (2 * area);
  const across = distance(a, b) + distance(c, d),
    along = distance(b, c) + distance(a, d);
  if (ratio < 0.82 || ratio > 1.12) return;
  const corners = (across < along ? [a, b, c, d] : [b, c, d, a]).map((p) => ({
    x: p.x / width,
    y: p.y / height,
  }));
  return plane(corners, width / height) ? corners : undefined;
}

function align(found: Point[], reference: Point[]) {
  let best = 0.16,
    answer: Point[] = [];
  for (const corners of [found, [found[2]!, found[3]!, found[0]!, found[1]!]]) {
    const shift = Math.max(...corners.map((p, i) => distance(p, reference[i]!)));
    if (shift < best) {
      answer = corners;
      best = shift;
    }
  }
  return answer;
}

type Command = {
  mode: 'paper' | 'dice' | 'tap' | 'manual' | 'reset';
  width?: number;
  height?: number;
  gray?: string;
  corners?: Point[];
  point?: Point;
};

// Keep only geometric anchors, never the source frame. While tracking is lost,
// hide distances instead of projecting them through stale camera geometry.
export function createCameraAnalyzer() {
  let anchors: Point[] = [],
    reference: Point[] = [];
  let frameAspect = 1,
    missing = 0;
  const clear = () => {
    anchors = [];
    reference = [];
    missing = 0;
  };
  return (json: string) => {
    const input = JSON.parse(json) as Command;
    let corners: Point[] = [],
      dice: Face[] = [];
    let invalid = false;
    if (input.mode === 'paper' || input.mode === 'dice') {
      const frame = scan(input.width!, input.height!, input.gray!, input.mode === 'dice');
      dice = frame.faces;
      corners = frame.paper;
      if (input.mode === 'paper' && input.width && input.height) {
        const aspect = input.width / input.height;
        if (aspect !== frameAspect) clear();
        frameAspect = aspect;
        if (corners.length === 4 && anchors.length && reference.length === 4)
          corners = align(corners, reference);
      }
    } else if (input.mode === 'manual') {
      clear();
    } else {
      corners = input.corners ?? [];
      if (input.mode === 'reset' || corners.length < 4) clear();
      if (input.mode === 'tap' && input.point && visible(input.point)) {
        if (corners.length < 4) {
          corners.push(input.point);
          if (corners.length === 4) {
            if (!plane(corners, frameAspect)) {
              invalid = true;
              corners = [];
            } else if (cross(corners[0]!, corners[1]!, corners[2]!) < 0) corners.reverse();
          }
        } else {
          const ground = plane(corners, frameAspect)?.ground(input.point);
          if (
            !ground ||
            !Number.isFinite(ground.x + ground.y) ||
            Math.max(Math.abs(ground.x), Math.abs(ground.y)) > 250
          )
            invalid = true;
          else if (anchors.length < 3) anchors.push(ground);
        }
      }
    }
    const transform = plane(corners, frameAspect);
    const pins = transform ? anchors.map(transform.image) : [];
    const tracked = pins.every(visible);
    if (tracked && transform) {
      reference = corners;
      missing = 0;
    } else if (input.mode === 'paper' && anchors.length) {
      // Bridge a momentary occlusion, but never carry points over to a new scene.
      if (++missing >= 4) clear();
    }
    if (!tracked)
      return JSON.stringify({ corners: [], dice, pins: [], distances: [], invalid: true });
    const distances = pins.length ? anchors.slice(1).map((p) => distance(p, anchors[0]!)) : [];
    return JSON.stringify({ corners, dice, pins, distances, invalid });
  };
}
