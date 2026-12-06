#!/usr/bin/env node
// Forma-3D 思路的最小可用实现：纯 Node 标准库，无第三方依赖。
//
// 提供两件事：
//   1) 参数化网格生成 / 变换（OBJ、STL 导出）
//   2) 零 GPU 四视角软渲染（PNG）+ 水密/覆盖率自检
//
// 接入方式：
//   node forma3d.mjs --request '{"tool":"forma3d_generate","prompt":"...","out_dir":"..."}'
//   node forma3d.mjs --mcp        # 行分隔 JSON-RPC，tools/list + tools/call
//
// 刻意不做：神经辐射场、任意文本到复杂拓扑、CSG 布尔。能力边界在
// README 与返回的 boundary 字段里写清楚，不拿假网格冒充生成结果。

import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { deflateSync } from 'node:zlib';
import process from 'node:process';

const VERSION = '0.1.0';
const VIEW_SIZE = 512;
const SUPERSAMPLE = 2;

class Mesh {
  constructor() {
    this.vertices = [];
    this.faces = [];
  }

  addVertex(x, y, z) {
    this.vertices.push([x, y, z]);
    return this.vertices.length - 1;
  }

  addFace(a, b, c) {
    if (a !== b && b !== c && a !== c) this.faces.push([a, b, c]);
  }

  addQuad(a, b, c, d) {
    this.addFace(a, b, c);
    this.addFace(a, c, d);
  }

  merge(other) {
    const base = this.vertices.length;
    for (const v of other.vertices) this.vertices.push([v[0], v[1], v[2]]);
    for (const f of other.faces) this.faces.push([f[0] + base, f[1] + base, f[2] + base]);
    return this;
  }
}

function box(w, h, d, cx = 0, cy = 0, cz = 0) {
  const m = new Mesh();
  const x0 = cx - w / 2, x1 = cx + w / 2;
  const y0 = cy - h / 2, y1 = cy + h / 2;
  const z0 = cz - d / 2, z1 = cz + d / 2;
  const v = [
    [x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0],
    [x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1],
  ];
  for (const p of v) m.addVertex(...p);
  m.addQuad(0, 1, 5, 4); // bottom (-Y)
  m.addQuad(3, 7, 6, 2); // top (+Y)
  m.addQuad(0, 3, 2, 1); // front (-Z)
  m.addQuad(1, 2, 6, 5); // right (+X)
  m.addQuad(4, 5, 6, 7); // back (+Z)
  m.addQuad(0, 4, 7, 3); // left (-X)
  return m;
}

function cylinder(radius, height, segments = 48, cx = 0, cz = 0) {
  const m = new Mesh();
  const y0 = -height / 2, y1 = height / 2;
  const bottom = [], top = [];
  for (let i = 0; i < segments; i++) {
    const a = (i / segments) * Math.PI * 2;
    const x = cx + Math.cos(a) * radius;
    const z = cz + Math.sin(a) * radius;
    bottom.push(m.addVertex(x, y0, z));
    top.push(m.addVertex(x, y1, z));
  }
  const cb = m.addVertex(cx, y0, cz);
  const ct = m.addVertex(cx, y1, cz);
  for (let i = 0; i < segments; i++) {
    const j = (i + 1) % segments;
    m.addQuad(bottom[i], bottom[j], top[j], top[i]);
    m.addFace(cb, bottom[j], bottom[i]);
    m.addFace(ct, top[i], top[j]);
  }
  return m;
}

function sphere(radius, segments = 48, rings = 24) {
  const m = new Mesh();
  const grid = [];
  for (let r = 0; r <= rings; r++) {
    const phi = (r / rings) * Math.PI;
    const y = Math.cos(phi) * radius;
    const rr = Math.sin(phi) * radius;
    const row = [];
    if (r === 0 || r === rings) {
      row.push(m.addVertex(0, y, 0));
    } else {
      for (let s = 0; s < segments; s++) {
        const a = (s / segments) * Math.PI * 2;
        row.push(m.addVertex(Math.cos(a) * rr, y, Math.sin(a) * rr));
      }
    }
    grid.push(row);
  }
  for (let r = 0; r < rings; r++) {
    const a = grid[r], b = grid[r + 1];
    if (a.length === 1) {
      for (let s = 0; s < segments; s++) m.addFace(a[0], b[s], b[(s + 1) % segments]);
    } else if (b.length === 1) {
      for (let s = 0; s < segments; s++) m.addFace(a[s], a[(s + 1) % segments], b[0]);
    } else {
      for (let s = 0; s < segments; s++) {
        const t = (s + 1) % segments;
        m.addQuad(a[s], a[t], b[t], b[s]);
      }
    }
  }
  return m;
}

function torus(major, minor, segments = 64, sides = 24) {
  const m = new Mesh();
  const grid = [];
  for (let i = 0; i < segments; i++) {
    const u = (i / segments) * Math.PI * 2;
    const row = [];
    for (let j = 0; j < sides; j++) {
      const v = (j / sides) * Math.PI * 2;
      const r = major + Math.cos(v) * minor;
      row.push(m.addVertex(Math.cos(u) * r, Math.sin(v) * minor, Math.sin(u) * r));
    }
    grid.push(row);
  }
  for (let i = 0; i < segments; i++) {
    const next = (i + 1) % segments;
    for (let j = 0; j < sides; j++) {
      const jn = (j + 1) % sides;
      m.addQuad(grid[i][j], grid[next][j], grid[next][jn], grid[i][jn]);
    }
  }
  return m;
}

// 旋转体：profile 为 [半径, 高度]，首尾半径必须为 0 才会封口。
function lathe(profile, segments = 64) {
  const m = new Mesh();
  const rings = [];
  for (const [radius, y] of profile) {
    const row = [];
    if (radius <= 1e-6) {
      row.push(m.addVertex(0, y, 0));
    } else {
      for (let i = 0; i < segments; i++) {
        const a = (i / segments) * Math.PI * 2;
        row.push(m.addVertex(Math.cos(a) * radius, y, Math.sin(a) * radius));
      }
    }
    rings.push(row);
  }
  for (let k = 0; k < rings.length - 1; k++) {
    const a = rings[k], b = rings[k + 1];
    if (a.length === 1 && b.length > 1) {
      for (let i = 0; i < segments; i++) m.addFace(a[0], b[(i + 1) % segments], b[i]);
    } else if (a.length > 1 && b.length === 1) {
      for (let i = 0; i < segments; i++) m.addFace(a[i], a[(i + 1) % segments], b[0]);
    } else if (a.length > 1 && b.length > 1) {
      for (let i = 0; i < segments; i++) {
        const n = (i + 1) % segments;
        m.addQuad(a[i], a[n], b[n], b[i]);
      }
    }
  }
  return m;
}

function gear(teeth = 16, radius = 1, toothDepth = 0.18, thickness = 0.35, hole = 0.28) {
  const m = new Mesh();
  // 齿轮轴向沿 Z：前/后视角能看到完整齿形。
  const depths = [-thickness / 2, thickness / 2];
  const rings = [];
  const n = teeth * 4;
  for (const z of depths) {
    const ring = [];
    for (let i = 0; i < n; i++) {
      const a = (i / n) * Math.PI * 2;
      const phase = i % 4;
      const r = phase === 1 || phase === 2 ? radius + toothDepth : radius;
      ring.push(m.addVertex(Math.cos(a) * r, Math.sin(a) * r, z));
    }
    rings.push(ring);
  }
  const cb = m.addVertex(0, 0, depths[0]);
  const ct = m.addVertex(0, 0, depths[1]);
  for (let i = 0; i < n; i++) {
    const j = (i + 1) % n;
    m.addQuad(rings[0][i], rings[0][j], rings[1][j], rings[1][i]);
    m.addFace(cb, rings[0][j], rings[0][i]);
    m.addFace(ct, rings[1][i], rings[1][j]);
  }
  if (hole > 0) {
    // 中心孔：用内圈侧面替换中心扇形封盖。
    const holeRings = [];
    for (const z of depths) {
      const ring = [];
      for (let i = 0; i < n; i++) {
        const a = (i / n) * Math.PI * 2;
        ring.push(m.addVertex(Math.cos(a) * hole, Math.sin(a) * hole, z));
      }
      holeRings.push(ring);
    }
    for (let i = 0; i < n; i++) {
      const j = (i + 1) % n;
      m.addFace(holeRings[0][i], holeRings[1][i], holeRings[1][j]);
      m.addFace(holeRings[0][i], holeRings[1][j], holeRings[0][j]);
    }
    // 上下环形端面（齿圈内到孔）
    for (let i = 0; i < n; i++) {
      const j = (i + 1) % n;
      m.addQuad(rings[0][i], holeRings[0][i], holeRings[0][j], rings[0][j]);
      m.addQuad(rings[1][i], rings[1][j], holeRings[1][j], holeRings[1][i]);
    }
    // 中心扇形封盖已由环形端面替代，移除避免非流形。
    m.faces = m.faces.filter((f) => f[0] !== cb && f[0] !== ct);
  }
  return m;
}

function table() {
  const m = box(2.2, 0.16, 1.3, 0, 0.92, 0);
  for (const [x, z] of [[-0.95, -0.52], [0.95, -0.52], [-0.95, 0.52], [0.95, 0.52]]) {
    m.merge(box(0.14, 0.92, 0.14, x, 0.46, z));
  }
  return m;
}

function chair() {
  const m = box(1.2, 0.14, 1.1, 0, 0.56, 0);
  m.merge(box(1.2, 1.05, 0.12, 0, 1.16, -0.49));
  for (const [x, z] of [[-0.5, -0.44], [0.5, -0.44], [-0.5, 0.44], [0.5, 0.44]]) {
    m.merge(box(0.12, 0.56, 0.12, x, 0.28, z));
  }
  return m;
}

function house() {
  const m = box(2.6, 1.6, 2.1, 0, 0.8, 0);
  // 屋顶替代盒体顶面；复用盒体顶部四角，保证屋檐边只被两个面共享。
  m.faces.splice(2, 2);
  const ridgeZ0 = m.addVertex(0, 2.45, -1.05);
  const ridgeZ1 = m.addVertex(0, 2.45, 1.05);
  m.addFace(3, 2, ridgeZ0); // 前山墙
  m.addFace(7, ridgeZ1, 6); // 后山墙
  m.addQuad(3, ridgeZ0, ridgeZ1, 7); // 左坡
  m.addQuad(2, 6, ridgeZ1, ridgeZ0); // 右坡
  return m;
}

function vase() {
  return lathe([
    [0, -1.05], [0.55, -1.05], [0.74, -0.86], [0.82, -0.45],
    [0.66, 0.05], [0.44, 0.42], [0.34, 0.68], [0.44, 0.92],
    [0.38, 1.02], [0.24, 1.02], [0.28, 0.86], [0.22, 0.56],
    [0, 0.42],
  ], 64);
}

function cup() {
  return lathe([
    [0, -0.9], [0.62, -0.9], [0.72, -0.78], [0.76, 0.62],
    [0.68, 0.74], [0.62, 0.74], [0.64, 0.58], [0.58, -0.6],
    [0.5, -0.72], [0, -0.72],
  ], 64);
}

function pickTemplate(prompt) {
  const p = prompt.toLowerCase();
  if (/(gear|齿轮|cog)/.test(p)) return 'gear';
  if (/(table|桌)/.test(p)) return 'table';
  if (/(chair|椅|凳)/.test(p)) return 'chair';
  if (/(house|房|屋)/.test(p)) return 'house';
  if (/(cup|mug|杯)/.test(p)) return 'cup';
  if (/(vase|瓶|花器|罐)/.test(p)) return 'vase';
  if (/(sphere|球)/.test(p)) return 'sphere';
  if (/(torus|ring|环|圈)/.test(p)) return 'torus';
  if (/(cylinder|柱|筒)/.test(p)) return 'cylinder';
  if (/(box|cube|盒|方块|立方)/.test(p)) return 'box';
  return 'vase';
}

function build(template, prompt) {
  const seed = parseInt(createHash('sha1').update(prompt).digest('hex').slice(0, 6), 16);
  const jitter = (seed % 7) / 100;
  switch (template) {
    case 'gear': return gear(12 + (seed % 9), 1, 0.18 + jitter, 0.4);
    case 'table': return table();
    case 'chair': return chair();
    case 'house': return house();
    case 'cup': return cup();
    case 'sphere': return sphere(1.05, 64, 32);
    case 'torus': return torus(0.9, 0.32, 72, 28);
    case 'cylinder': return cylinder(0.85, 2, 64);
    case 'box': return box(1.6, 1.6, 1.6);
    case 'vase':
    default: return vase();
  }
}

function triangleCount(mesh) {
  return mesh.faces.length;
}

function computeStats(mesh) {
  let min = [Infinity, Infinity, Infinity];
  let max = [-Infinity, -Infinity, -Infinity];
  for (const [x, y, z] of mesh.vertices) {
    min = [Math.min(min[0], x), Math.min(min[1], y), Math.min(min[2], z)];
    max = [Math.max(max[0], x), Math.max(max[1], y), Math.max(max[2], z)];
  }
  const size = [max[0] - min[0], max[1] - min[1], max[2] - min[2]];
  let volume = 0;
  for (const [a, b, c] of mesh.faces) {
    const va = mesh.vertices[a], vb = mesh.vertices[b], vc = mesh.vertices[c];
    volume += (va[0] * (vb[1] * vc[2] - vb[2] * vc[1]) -
      va[1] * (vb[0] * vc[2] - vb[2] * vc[0]) +
      va[2] * (vb[0] * vc[1] - vb[1] * vc[0])) / 6;
  }
  return {
    vertices: mesh.vertices.length,
    triangles: triangleCount(mesh),
    bounds: { min, max, size },
    volume: Math.abs(volume),
  };
}

function manifoldReport(mesh) {
  const edges = new Map();
  for (const [a, b, c] of mesh.faces) {
    for (const [u, v] of [[a, b], [b, c], [c, a]]) {
      const key = u < v ? `${u}:${v}` : `${v}:${u}`;
      edges.set(key, (edges.get(key) || 0) + 1);
    }
  }
  let bad = 0;
  for (const count of edges.values()) if (count !== 2) bad++;
  return { watertight: bad === 0, non_manifold_edges: bad, edges: edges.size };
}

function normalizeForRender(mesh) {
  const s = computeStats(mesh);
  const c = [
    (s.bounds.min[0] + s.bounds.max[0]) / 2,
    (s.bounds.min[1] + s.bounds.max[1]) / 2,
    (s.bounds.min[2] + s.bounds.max[2]) / 2,
  ];
  const scale = 1 / Math.max(s.bounds.size[0], s.bounds.size[1], s.bounds.size[2], 1e-6);
  return { center: c, scale };
}

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (const b of buf) c = CRC_TABLE[(c ^ b) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function pngChunk(type, data) {
  const t = Buffer.from(type, 'ascii');
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([t, data])));
  return Buffer.concat([len, t, data, crc]);
}

function encodePng(width, height, rgba) {
  const raw = Buffer.alloc((width * 4 + 1) * height);
  for (let y = 0; y < height; y++) {
    raw[y * (width * 4 + 1)] = 0;
    rgba.copy(raw, y * (width * 4 + 1) + 1, y * width * 4, (y + 1) * width * 4);
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8;
  ihdr[9] = 6;
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    pngChunk('IHDR', ihdr),
    pngChunk('IDAT', deflateSync(raw, { level: 9 })),
    pngChunk('IEND', Buffer.alloc(0)),
  ]);
}

function renderView(mesh, view) {
  const size = VIEW_SIZE * SUPERSAMPLE;
  const pixels = Buffer.alloc(size * size * 4);
  const zbuf = new Float32Array(size * size).fill(-Infinity);
  for (let i = 0; i < size * size; i++) {
    pixels[i * 4] = 14;
    pixels[i * 4 + 1] = 18;
    pixels[i * 4 + 2] = 24;
    pixels[i * 4 + 3] = 255;
  }
  const { center, scale } = normalizeForRender(mesh);
  const dir = view.dir;
  const up = Math.abs(dir[1]) > 0.9 ? [0, 0, 1] : [0, 1, 0];
  const right = normalize(cross(up, dir));
  const up2 = normalize(cross(dir, right));
  const fit = size * 0.38 * scale;
  const project = (v) => {
    const p = [v[0] - center[0], v[1] - center[1], v[2] - center[2]];
    return [
      size / 2 + dot(p, right) * fit,
      size / 2 - dot(p, up2) * fit,
      dot(p, dir) * fit,
    ];
  };
  const light = normalize([0.45, 0.8, 0.55]);
  const base = view.color;
  for (const [ia, ib, ic] of mesh.faces) {
    const a = project(mesh.vertices[ia]);
    const b = project(mesh.vertices[ib]);
    const c = project(mesh.vertices[ic]);
    const minX = Math.max(0, Math.floor(Math.min(a[0], b[0], c[0])));
    const maxX = Math.min(size - 1, Math.ceil(Math.max(a[0], b[0], c[0])));
    const minY = Math.max(0, Math.floor(Math.min(a[1], b[1], c[1])));
    const maxY = Math.min(size - 1, Math.ceil(Math.max(a[1], b[1], c[1])));
    if (maxX < minX || maxY < minY) continue;
    const area = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]);
    if (Math.abs(area) < 1e-9) continue;
    const n = faceNormal(mesh.vertices[ia], mesh.vertices[ib], mesh.vertices[ic]);
    const shade = Math.max(0.18, Math.abs(dot(n, light))) * 0.85 + 0.15;
    const col = [
      Math.min(255, Math.round(base[0] * shade)),
      Math.min(255, Math.round(base[1] * shade)),
      Math.min(255, Math.round(base[2] * shade)),
      255,
    ];
    for (let y = minY; y <= maxY; y++) {
      for (let x = minX; x <= maxX; x++) {
        const px = x + 0.5, py = y + 0.5;
        const w0 = ((b[0] - px) * (c[1] - py) - (b[1] - py) * (c[0] - px)) / area;
        const w1 = ((c[0] - px) * (a[1] - py) - (c[1] - py) * (a[0] - px)) / area;
        const w2 = 1 - w0 - w1;
        if (w0 < 0 || w1 < 0 || w2 < 0) continue;
        const z = w0 * a[2] + w1 * b[2] + w2 * c[2];
        const idx = y * size + x;
        if (z <= zbuf[idx]) continue;
        zbuf[idx] = z;
        pixels[idx * 4] = col[0];
        pixels[idx * 4 + 1] = col[1];
        pixels[idx * 4 + 2] = col[2];
      }
    }
  }
  // 超采样降采样，去掉锯齿。
  const out = Buffer.alloc(VIEW_SIZE * VIEW_SIZE * 4);
  const ss = SUPERSAMPLE;
  let covered = 0;
  for (let y = 0; y < VIEW_SIZE; y++) {
    for (let x = 0; x < VIEW_SIZE; x++) {
      let r = 0, g = 0, b = 0;
      for (let dy = 0; dy < ss; dy++) {
        for (let dx = 0; dx < ss; dx++) {
          const i = ((y * ss + dy) * size + (x * ss + dx)) * 4;
          r += pixels[i]; g += pixels[i + 1]; b += pixels[i + 2];
        }
      }
      const n = ss * ss;
      const o = (y * VIEW_SIZE + x) * 4;
      out[o] = Math.round(r / n);
      out[o + 1] = Math.round(g / n);
      out[o + 2] = Math.round(b / n);
      out[o + 3] = 255;
      if (Math.abs(out[o] - 14) + Math.abs(out[o + 1] - 18) + Math.abs(out[o + 2] - 24) > 8) covered++;
    }
  }
  return {
    png: encodePng(VIEW_SIZE, VIEW_SIZE, out),
    coverage: covered / (VIEW_SIZE * VIEW_SIZE),
  };
}

function dot(a, b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; }
function cross(a, b) {
  return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
}
function normalize(v) {
  const l = Math.hypot(v[0], v[1], v[2]) || 1;
  return [v[0] / l, v[1] / l, v[2] / l];
}
function faceNormal(a, b, c) {
  return normalize(cross([b[0] - a[0], b[1] - a[1], b[2] - a[2]], [c[0] - a[0], c[1] - a[1], c[2] - a[2]]));
}

function toObj(mesh, name) {
  const lines = [`# Forma3D ${VERSION} ${name}`, `o ${name}`];
  for (const [x, y, z] of mesh.vertices) lines.push(`v ${fmt(x)} ${fmt(y)} ${fmt(z)}`);
  for (const [a, b, c] of mesh.faces) lines.push(`f ${a + 1} ${b + 1} ${c + 1}`);
  return lines.join('\n') + '\n';
}

function toStl(mesh, name) {
  const header = Buffer.alloc(80);
  header.write(`Forma3D ${VERSION} ${name}`.slice(0, 80), 'ascii');
  const count = Buffer.alloc(4);
  count.writeUInt32LE(mesh.faces.length);
  const parts = [header, count];
  for (const [a, b, c] of mesh.faces) {
    const n = faceNormal(mesh.vertices[a], mesh.vertices[b], mesh.vertices[c]);
    const buf = Buffer.alloc(50);
    const vals = [...n, ...mesh.vertices[a], ...mesh.vertices[b], ...mesh.vertices[c]];
    for (let i = 0; i < 12; i++) buf.writeFloatLE(vals[i], i * 4);
    buf.writeUInt16LE(0, 48);
    parts.push(buf);
  }
  return Buffer.concat(parts);
}

function fmt(n) {
  return Number.isFinite(n) ? Number(n.toFixed(6)).toString() : '0';
}

function safeOutDir(raw) {
  if (!raw) throw new Error('缺少 out_dir');
  return path.resolve(raw);
}

function ensureDir(dir) {
  mkdirSync(dir, { recursive: true });
  return dir;
}

function slug(name) {
  return (name || 'model').replace(/[^a-zA-Z0-9_-]+/g, '_').slice(0, 48) || 'model';
}

const VIEWS = [
  { key: 'front', label: '前视', dir: [0, 0, 1], color: [126, 200, 255] },
  { key: 'right', label: '右视', dir: [1, 0, 0], color: [142, 226, 196] },
  { key: 'back', label: '后视', dir: [0, 0, -1], color: [196, 166, 255] },
  { key: 'left', label: '左视', dir: [-1, 0, 0], color: [255, 190, 130] },
];

function renderAll(mesh, outDir, name) {
  const previews = [];
  for (const view of VIEWS) {
    const r = renderView(mesh, view);
    const file = path.join(outDir, `${name}_${view.key}.png`);
    writeFileSync(file, r.png);
    previews.push({ view: view.key, label: view.label, path: file, bytes: r.png.length, coverage: Number(r.coverage.toFixed(4)) });
  }
  return previews;
}

function selfCheck(mesh, stats, previews) {
  const issues = [];
  const manifold = manifoldReport(mesh);
  if (mesh.faces.length === 0) issues.push('网格没有三角面');
  if (mesh.vertices.length === 0) issues.push('网格没有顶点');
  if (!manifold.watertight) issues.push(`存在 ${manifold.non_manifold_edges} 条非流形边`);
  if (stats.volume <= 1e-9) issues.push('体积为 0，可能是退化网格');
  for (const p of previews) {
    if (p.bytes < 2000) issues.push(`${p.label}预览图过小`);
    if (p.coverage < 0.01) issues.push(`${p.label}预览图几乎没有模型像素`);
  }
  return {
    ok: issues.length === 0,
    issues,
    watertight: manifold.watertight,
    non_manifold_edges: manifold.non_manifold_edges,
    edge_count: manifold.edges,
    previews_non_empty: previews.every((p) => p.coverage >= 0.01),
    checked_views: previews.length,
  };
}

function generate(args) {
  const prompt = String(args.prompt || '').trim();
  if (!prompt) throw new Error('缺少 prompt');
  const outDir = ensureDir(safeOutDir(args.out_dir));
  const template = String(args.template || pickTemplate(prompt));
  const mesh = build(template, prompt);
  const stats = computeStats(mesh);
  const name = slug(args.name || `${template}_${Date.now()}`);
  const objPath = path.join(outDir, `${name}.obj`);
  const stlPath = path.join(outDir, `${name}.stl`);
  writeFileSync(objPath, toObj(mesh, name));
  writeFileSync(stlPath, toStl(mesh, name));
  const previews = renderAll(mesh, outDir, name);
  const check = selfCheck(mesh, stats, previews);
  const report = {
    ok: check.ok,
    engine: `forma3d-lite/${VERSION}`,
    mode: 'parametric',
    prompt,
    template,
    interpreted: template,
    boundary:
      '参数化模板 + 网格变换；不是任意文本到复杂拓扑，也没有 CSG 布尔/神经生成。' +
      '可选模板：vase/cup/gear/table/chair/house/sphere/torus/cylinder/box。',
    mesh: mesh.vertices.flat().map((n) => Number(n.toFixed(6))),
    faces: mesh.faces.flat(),
    stats,
    self_check: check,
    files: { obj: objPath, stl: stlPath },
    previews,
    summary: check.ok
      ? `已生成${template}：${stats.vertices} 顶点 / ${stats.triangles} 三角面，水密，四视角自检通过。`
      : `生成${template}但自检未通过：${check.issues.join('；')}`,
  };
  const reportPath = path.join(outDir, `${name}.json`);
  writeFileSync(reportPath, JSON.stringify(report, null, 2));
  report.report = reportPath;
  return report;
}

function parseObj(text) {
  const mesh = new Mesh();
  for (const line of text.split(/\r?\n/)) {
    const parts = line.trim().split(/\s+/);
    if (parts[0] === 'v' && parts.length >= 4) {
      mesh.addVertex(Number(parts[1]), Number(parts[2]), Number(parts[3]));
    } else if (parts[0] === 'f' && parts.length >= 4) {
      const idx = parts.slice(1).map((p) => parseInt(p.split('/')[0], 10) - 1);
      for (let i = 1; i + 1 < idx.length; i++) mesh.addFace(idx[0], idx[i], idx[i + 1]);
    }
  }
  return mesh;
}

function transform(args) {
  const source = path.resolve(String(args.source || ''));
  const outDir = ensureDir(safeOutDir(args.out_dir));
  if (!source.startsWith(outDir + path.sep) && source !== outDir) {
    throw new Error('source 必须位于本次 out_dir 内，拒绝越界读取');
  }
  const mesh = parseObj(readFileSync(source, 'utf8'));
  const scale = Number(args.scale ?? 1);
  const ry = Number(args.rotate_y ?? 0) * Math.PI / 180;
  const tx = Number(args.translate?.[0] ?? 0);
  const ty = Number(args.translate?.[1] ?? 0);
  const tz = Number(args.translate?.[2] ?? 0);
  const cos = Math.cos(ry), sin = Math.sin(ry);
  mesh.vertices = mesh.vertices.map(([x, y, z]) => {
    const sx = x * scale, sy = y * scale, sz = z * scale;
    return [sx * cos + sz * sin + tx, sy + ty, -sx * sin + sz * cos + tz];
  });
  const stats = computeStats(mesh);
  const name = slug(args.name || `modified_${Date.now()}`);
  const objPath = path.join(outDir, `${name}.obj`);
  const stlPath = path.join(outDir, `${name}.stl`);
  writeFileSync(objPath, toObj(mesh, name));
  writeFileSync(stlPath, toStl(mesh, name));
  const previews = renderAll(mesh, outDir, name);
  const check = selfCheck(mesh, stats, previews);
  const report = {
    ok: check.ok,
    engine: `forma3d-lite/${VERSION}`,
    mode: 'transform',
    boundary: '只支持对已有 OBJ 做缩放/绕 Y 旋转/平移；不做拓扑编辑或布尔。',
    mesh: mesh.vertices.flat().map((n) => Number(n.toFixed(6))),
    faces: mesh.faces.flat(),
    stats,
    self_check: check,
    files: { obj: objPath, stl: stlPath },
    previews,
    summary: check.ok ? `已变换网格：${stats.vertices} 顶点 / ${stats.triangles} 三角面，四视角自检通过。` : `变换后自检未通过：${check.issues.join('；')}`,
  };
  const reportPath = path.join(outDir, `${name}.json`);
  writeFileSync(reportPath, JSON.stringify(report, null, 2));
  report.report = reportPath;
  return report;
}

const TOOLS = [
  {
    name: 'forma3d_generate',
    description: '按一句描述生成参数化网格，导出 OBJ/STL 并渲染四视角 PNG，返回自查结果。',
    inputSchema: {
      type: 'object',
      required: ['prompt', 'out_dir'],
      properties: {
        prompt: { type: 'string', description: '中文或英文描述，如“一个带齿的齿轮”' },
        out_dir: { type: 'string' },
        name: { type: 'string' },
        template: { type: 'string', enum: ['vase', 'cup', 'gear', 'table', 'chair', 'house', 'sphere', 'torus', 'cylinder', 'box'] },
      },
    },
  },
  {
    name: 'forma3d_transform',
    description: '对 out_dir 内已有 OBJ 做缩放/旋转/平移，重新导出并四视角自检。',
    inputSchema: {
      type: 'object',
      required: ['source', 'out_dir'],
      properties: {
        source: { type: 'string' },
        out_dir: { type: 'string' },
        scale: { type: 'number' },
        rotate_y: { type: 'number' },
        translate: { type: 'array', items: { type: 'number' } },
        name: { type: 'string' },
      },
    },
  },
];

function callTool(name, args) {
  if (name === 'forma3d_generate') return generate(args);
  if (name === 'forma3d_transform') return transform(args);
  throw new Error(`未知工具：${name}`);
}

function handleRpc(msg) {
  const id = msg.id ?? null;
  try {
    if (msg.method === 'initialize') {
      return { jsonrpc: '2.0', id, result: { protocolVersion: '2024-11-05', serverInfo: { name: 'forma3d-lite', version: VERSION }, tools: TOOLS } };
    }
    if (msg.method === 'tools/list') {
      return { jsonrpc: '2.0', id, result: { tools: TOOLS } };
    }
    if (msg.method === 'tools/call') {
      const result = callTool(msg.params?.name, msg.params?.arguments || {});
      return { jsonrpc: '2.0', id, result: { content: [{ type: 'text', text: result.summary }], structuredContent: result, isError: !result.ok } };
    }
    return { jsonrpc: '2.0', id, error: { code: -32601, message: `未知方法：${msg.method}` } };
  } catch (e) {
    return { jsonrpc: '2.0', id, error: { code: -32000, message: e.message } };
  }
}

function main() {
  const argv = process.argv.slice(2);
  if (argv.includes('--version')) {
    console.log(VERSION);
    return;
  }
  if (argv.includes('--mcp')) {
    let buf = '';
    process.stdin.setEncoding('utf8');
    process.stdin.on('data', (chunk) => {
      buf += chunk;
      let idx;
      while ((idx = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, idx).trim();
        buf = buf.slice(idx + 1);
        if (!line) continue;
        try {
          process.stdout.write(JSON.stringify(handleRpc(JSON.parse(line))) + '\n');
        } catch (e) {
          process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: null, error: { code: -32700, message: e.message } }) + '\n');
        }
      }
    });
    return;
  }
  const idx = argv.indexOf('--request');
  const raw = idx >= 0 ? argv[idx + 1] : argv[0];
  if (!raw) {
    console.error('用法：node forma3d.mjs --request \'{"tool":"forma3d_generate",...}\' 或 --mcp');
    process.exit(2);
  }
  try {
    const req = JSON.parse(raw);
    const out = req.tool
      ? callTool(req.tool, req)
      : callTool(req.name, req.arguments || {});
    console.log(JSON.stringify(out));
  } catch (e) {
    console.log(JSON.stringify({ ok: false, error: e.message }));
    process.exit(1);
  }
}

main();
