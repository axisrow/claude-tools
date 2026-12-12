import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { gunzipSync } from 'node:zlib'
import { createHash } from 'node:crypto'

let Player
async function localPlayer() {
  if (!Player) {
    const { DotLottie } = await import('@lottiefiles/dotlottie-web')
    const wasm = createRequire(import.meta.url).resolve('@lottiefiles/dotlottie-web/dotlottie-player.wasm')
    DotLottie.setWasmUrl('data:application/wasm;base64,' + readFileSync(wasm).toString('base64'))
    Player = DotLottie
  }
  return Player
}

export function checkAlpha(rgba, label) {
  let clear = false, solid = false
  for (let i = 3; i < rgba.length; i += 4) {
    if (rgba[i] < 12) clear = true
    if (rgba[i] > 240) solid = true
    if (solid && clear) return
  }
  throw Error(label + ': expected both transparent background and opaque artwork')
}

// Inspect actual rendered frames. The out point in Lottie is exclusive.
export async function inspectTgs(bytes, recipe) {
  const data = gunzipSync(bytes, { maxOutputLength: 16 * 1024 * 1024 }).toString()
  const { w, h, ip, op, fr } = JSON.parse(data)
  const ticks = op - ip
  if (!(fr > 0 && fr <= 120 && Number.isInteger(ticks) && ticks > 0 && ticks <= 600))
    throw Error('Invalid TGS timeline')
  const Player = await localPlayer()
  const player = new Player({ canvas: { width: 512, height: 512 }, data,
    autoplay: false, useFrameInterpolation: false })
  const ids = new Map(), runs = [], poses = new Map()
  try {
    await new Promise((resolve, reject) => {
      if (player.isLoaded) return resolve()
      const timer = setTimeout(() => reject(Error('TGS loading timed out')), 10000)
      player.addEventListener('load', () => { clearTimeout(timer); resolve() })
      player.addEventListener('loadError', () => { clearTimeout(timer); reject(Error('Cannot render TGS')) })
    })
    if (recipe && (w !== 512 || h !== 512 || fr !== 60 || ticks !== recipe.ticks || player.totalFrames !== ticks))
      throw Error('Unexpected TGS dimensions, frame rate or duration')
    let phase = 0
    for (let i = 0; i < ticks; i++) {
      player.setFrame(i)
      const rgba = player.buffer
      if (rgba?.length !== 512 * 512 * 4) throw Error('Empty TGS render at frame ' + i)
      const hash = createHash('sha256').update(rgba).digest('hex')
      if (!ids.has(hash)) ids.set(hash, ids.size + 1)
      const id = ids.get(hash)
      if (runs.at(-1)?.[0] === id) runs.at(-1)[1]++
      else runs.push([id, 1])
      if (!recipe) continue
      if (recipe.timeline[phase+1]?.start === i) phase++
      const key = recipe.timeline[phase].id
      if (!poses.has(key)) {
        checkAlpha(rgba, 'TGS pose ' + key)
        poses.set(key, Buffer.from(rgba))
      } else if (!poses.get(key).equals(rgba)) {
        throw Error('Unstable hold at TGS frame ' + i)
      }
    }
    if (recipe && ids.size !== poses.size)
      throw Error('Separate poses became identical in TGS. Reuse one id or revise the palette.')
  } finally {
    player.destroy()
  }
  const report = { bytes: bytes.length, width: w, height: h, fps: fr, frames: ticks,
    ms: Math.round(ticks * 1000 / fr), distinct: ids.size, matchingEnds: runs[0][0] === runs.at(-1)[0],
    runs: runs.map(([pose, frames]) => ({ pose, frames, ms: +(frames * 1000 / fr).toFixed(2) })) }
  return { report, poses }
}
