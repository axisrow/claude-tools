// Vector cels for flat, outlined sticker art. No raster assets inside the TGS.
import { createRequire } from 'node:module'
import { gzipSync } from 'node:zlib'
import { dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

export const SIDE = 1024
const pixels = SIDE * SIDE
const value = k => ({ a: 0, k })
const round = n => Math.round(n * 10) / 10
const unit = 512 / (10 * SIDE)
const delta = (x, y) => [round(x * unit), round(-y * unit)]

// Potrace emits relative cubic controls in tenths of a pixel, Y up.
// Lottie uses absolute vertices and tangents relative to each endpoint.
function contours(d) {
  const tokens = d.match(/[a-z]|[-+]?(?:\d+\.?\d*|\.\d+)/gi) ?? []
  const paths = []
  let j = 0, op, shape, x = 0, y = 0, x0, y0
  function number() {
    const n = Number(tokens[j++])
    if (!Number.isFinite(n)) throw Error('Invalid Potrace coordinate')
    return n
  }
  function vertex(nx, ny, incoming = [0, 0]) {
    shape.v.push([round(nx * unit), round(512 - ny * unit)])
    shape.i.push(incoming)
    shape.o.push([0, 0])
    x = nx
    y = ny
  }
  while (j < tokens.length) {
    if (/^[a-z]$/i.test(tokens[j])) op = tokens[j++]
    if (op === 'M' || op === 'm') {
      x0 = (op === 'M' ? 0 : x) + number()
      y0 = (op === 'M' ? 0 : y) + number()
      shape = { i: [], o: [], v: [], c: true }
      vertex(x0, y0)
      op = op === 'M' ? 'L' : 'l'
    } else if (op === 'c') {
      const x1 = number(), y1 = number(), x2 = number(), y2 = number()
      const x3 = number(), y3 = number()
      shape.o[shape.o.length - 1] = delta(x1, y1)
      vertex(x + x3, y + y3, delta(x2 - x3, y2 - y3))
    } else if (op === 'l' || op === 'L') {
      vertex((op === 'l' ? x : 0) + number(), (op === 'l' ? y : 0) + number())
    } else if (op === 'z' || op === 'Z') {
      if (x === x0 && y === y0 && shape.v.length > 1) {
        shape.i[0] = shape.i.pop()
        shape.v.pop()
        shape.o.pop()
      }
      if (shape.v.length >= 2) paths.push({ ty: 'sh', ks: value(shape) })
      x = x0
      y = y0
      op = null
    } else throw Error('Unsupported Potrace command ' + op)
  }
  return paths
}

function distance(r, g, b, rgb) {
  return (r - rgb[0]) ** 2 + (g - rgb[1]) ** 2 + (b - rgb[2]) ** 2
}

// A single palette across the loop prevents fluctuating green and outlines.
function inferPalette(frames) {
  const bins = new Map()
  let count = 0
  for (const buf of frames.values()) {
    for (let i = 0; i < buf.length; i += 20) {
      if (buf[i + 3] < 244) continue
      const r = buf[i], g = buf[i + 1], b = buf[i + 2]
      const key = (r >> 4) * 256 + (g >> 4) * 16 + (b >> 4)
      if (!bins.has(key)) bins.set(key, [0, 0, 0, 0])
      const bin = bins.get(key)
      bin[0] += r
      bin[1] += g
      bin[2] += b
      bin[3]++
      count++
    }
  }
  const palette = [[7, 7, 7], [255, 255, 255]]
  for (const [r, g, b, n] of [...bins.values()].sort((a, b) => b[3] - a[3])) {
    if (palette.length >= 13 || n < count * 0.00055) break
    const color = [r, g, b].map(x => Math.round(x / n))
    if (palette.every(c => distance(...color, c) > 48 ** 2)) palette.push(color)
  }
  return palette
}

function quantize(buf, palette) {
  const labels = new Int16Array(pixels)
  for (let k = 0; k < pixels; k++) {
    const i = 4 * k
    if (buf[i + 3] < 128) { labels[k] = -1; continue }
    let best = Infinity
    for (let p = 0; p < palette.length; p++) {
      const diff = distance(buf[i], buf[i + 1], buf[i + 2], palette[p])
      if (diff < best) { best = diff; labels[k] = p }
    }
  }
  return labels
}

async function trace(labels, palette, potrace, tolerance, specks) {
  const shapes = []
  const data = new Uint8ClampedArray(pixels * 4)
  const transform = { ty: 'tr', a: value([0,0]), p: value([0,0]), s: value([100,100]),
    r: value(0), o: value(100), sk: value(0), sa: value(0) }
  for (const [index, rgb] of palette.entries()) {
    let area = 0
    for (let k = 0; k < pixels; k++) {
      // Full ink silhouette behind all fills keeps holes and eyelid strokes clean.
      const yes = index === 0 ? labels[k] >= 0 : labels[k] === index
      if (yes) area++
      data[4*k] = data[4*k+1] = data[4*k+2] = yes ? 0 : 255
      data[4*k+3] = 255
    }
    if (area <= specks) continue
    const d = await potrace({ data, width: SIDE, height: SIDE }, {
      extractcolors: false, pathonly: true, turdsize: specks, opticurve: 1,
      opttolerance: tolerance, alphamax: 1.1,
    })
    const paths = d.flatMap(contours)
    if (!paths.length) continue
    const fill = { ty: 'fl', c: value(rgb.map(x => +(x/255).toFixed(4)).concat(1)),
      o: value(100), r: 2 }
    shapes.unshift({ ty: 'gr', it: [...paths, fill, transform] })
  }
  if (!shapes.length) throw Error('No usable contours in a pose')
  return shapes
}

export async function vectorize(frames, timeline, ticks, colors) {
  // The pinned Emscripten build references these CommonJS globals in Node.
  globalThis.require = createRequire(import.meta.url)
  globalThis.__dirname = dirname(fileURLToPath(import.meta.url))
  const { potrace, init } = await import('esm-potrace-wasm')
  await init()
  const palette = colors ? colors.map(hex => hex.match(/[0-9a-f]{2}/gi).map(h => parseInt(h, 16))) : inferPalette(frames)
  const maps = [...frames].map(([id, buf]) => [id, quantize(buf, palette)])
  const sizes = []
  for (const [tolerance, specks] of [[0.65, 20], [1.1, 42], [1.8, 80]]) {
    const layers = []
    for (const [id, labels] of maps) {
      const shapes = await trace(labels, palette, potrace, tolerance, specks)
      // Hold opacity switches avoid double exposures at adjacent layer endpoints.
      const opacity = []
      for (const step of timeline) {
        const alpha = step.id === id ? 100 : 0
        if (opacity.at(-1)?.s[0] !== alpha) opacity.push({ t: step.start, s: [alpha], h: 1 })
      }
      const ks = { o: { a: 1, k: opacity }, r: value(0), a: value([0,0,0]),
        p: value([0,0,0]), s: value([100,100,100]) }
      layers.push({ ty: 4, ind: layers.length+1, nm: 'Pose '+id, ks, shapes,
        ip: 0, op: ticks, st: 0, sr: 1, ddd: 0, ao: 0, bm: 0 })
    }
    const doc = { tgs: 1, v: '5.7.4', fr: 60, ip: 0, op: ticks, w: 512, h: 512,
      ddd: 0, assets: [], layers }
    const bytes = gzipSync(JSON.stringify(doc), { level: 9 })
    sizes.push(bytes.length)
    if (bytes.length <= 64000) return { bytes, sizes, palette, tolerance }
  }
  return { sizes, palette }
}
