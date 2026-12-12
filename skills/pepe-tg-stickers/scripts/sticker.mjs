#!/usr/bin/env node
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync,
  statSync, writeFileSync } from 'node:fs'
import { basename, dirname, join, resolve } from 'node:path'
import { inspectTgs } from './lottie.mjs'
import { vectorize, SIDE } from './vector.mjs'
import { exportMedia, readPose } from './media.mjs'

const usage = `node sticker.mjs build RECIPE.json NEW_OUTPUT_DIR [--webm-only]
node sticker.mjs inspect FILE.tgs_OR_DIRECTORY
Recipe: {"name":"pepe_wave","timeline":[["01",300],["02",100],["03",400],["02",100],["01",100]]}
Read square transparent PNGs from frames/ next to the recipe. Durations are in ms.
Optional fields: "frames" (source directory), "palette" (hex RGB list, dark outline first).`

function loadRecipe(file) {
  const obj = JSON.parse(readFileSync(file, 'utf8'))
  const { name, palette, frames = 'frames' } = obj
  if (!/^[a-zA-Z0-9_-]+$/.test(name) || typeof name !== 'string') throw Error('Invalid sticker name')
  if (palette !== undefined && (!Array.isArray(palette) || palette.length < 2 ||
      !palette.every(c => typeof c === 'string' && /^#?[a-f0-9]{6}$/i.test(c))))
    throw Error('Expected a list of RGB hex colors starting with the outline color')
  if (!Array.isArray(obj.timeline) || !obj.timeline.length) throw Error('Missing timeline')
  const timeline = []
  let ticks = 0, ms = 0
  for (const item of obj.timeline) {
    if (!Array.isArray(item) || item.length !== 2 || typeof item[0] !== 'string' ||
        !/^[a-zA-Z0-9_-]+$/.test(item[0]) || !Number.isFinite(item[1]) || item[1] <= 0)
      throw Error('Each timeline entry must be ["pose_id", positive_ms]')
    const [id, duration] = item
    ms += duration
    const end = Math.round(ms * 60 / 1000)
    if (ms > 3000.001 || end > 180) throw Error('The loop exceeds 3 seconds')
    if (end === ticks) throw Error('Pose too short at 60 fps: '+id)
    if (timeline.at(-1)?.id !== id) timeline.push({id, start: ticks})
    ticks = end
  }
  const ids = [...new Set(timeline.map(step => step.id))]
  if (ids.length < 2) throw Error('Animated sticker needs at least two poses')
  return { name, palette, frames: resolve(dirname(file), frames), timeline, ticks, ids }
}

async function build(file, out, webOnly) {
  const recipe = loadRecipe(file)
  if (existsSync(out)) throw Error('Refusing to overwrite an existing output. Choose a new directory: '+out)
  const load = side => new Map(recipe.ids.map(id => [id, readPose(join(recipe.frames, id+'.png'), side)]))
  const report = { name: recipe.name, timeline60: recipe.timeline,
    matchingEndPose: recipe.timeline[0].id === recipe.timeline.at(-1).id, warnings: [] }
  let tgs, poses
  if (!webOnly) {
    const { bytes, sizes, palette, tolerance } = await vectorize(load(SIDE), recipe.timeline, recipe.ticks, recipe.palette)
    report.vector = { sizes, tolerance, palette: palette.map(c => Buffer.from(c).toString('hex')) }
    if (bytes) {
      const result = await inspectTgs(bytes, recipe)
      poses = result.poses
      report.tgs = result.report
      tgs = bytes
    } else report.warnings.push('TGS above 64000 bytes after simplification. Exporting original poses as video only.')
  }
  if (!poses) poses = load(512)
  mkdirSync(dirname(out), { recursive: true })
  const temp = mkdtempSync(join(dirname(out), '.pepe-render-'))
  try {
    if (tgs) writeFileSync(join(temp,recipe.name+'.tgs'), tgs)
    Object.assign(report, exportMedia(poses,recipe,temp))
    if (report.webm.cues.length < recipe.timeline.length)
      report.warnings.push('Some 60 fps poses are shorter than one 30 fps frame. Review the video timing.')
    if (!report.matchingEndPose)
      report.warnings.push('Different opening and closing poses. Check the wrap visually.')
    writeFileSync(join(temp,'report.json'), JSON.stringify(report,null,2)+'\n')
    renameSync(temp,out)
  } finally {
    if (existsSync(temp)) rmSync(temp, { recursive: true, force: true })
  }
  return { out, tgsBytes: tgs?.length ?? null, webmBytes: report.webm.bytes, gifBytes: report.gif.bytes,
    poses: poses.size, frames60: recipe.ticks, ms: recipe.ticks * 1000/60, warnings: report.warnings }
}

async function inspect(source) {
  const files = statSync(source).isDirectory()
    ? readdirSync(source).filter(n => /\.tgs$/i.test(n)).sort().map(n => join(source,n))
    : [source]
  if (!files.length) throw Error('No TGS files found')
  const rows = []
  for (const file of files) {
    const { report } = await inspectTgs(readFileSync(file))
    rows.push({ file: basename(file), ...report })
  }
  return rows
}

try {
  const [cmd, src, out, flag, ...extra] = process.argv.slice(2)
  if (!cmd || cmd === '--help') console.log(usage)
  else if (cmd === 'build' && src && out && (!flag || flag === '--webm-only') && !extra.length)
    console.log(JSON.stringify(await build(resolve(src),resolve(out),!!flag),null,2))
  else if (cmd === 'inspect' && src && !out)
    console.log(JSON.stringify(await inspect(resolve(src)),null,2))
  else throw Error(usage)
} catch (e) {
  console.error(e.message)
  if (e.code === 'ERR_MODULE_NOT_FOUND')
    console.error('Install the pinned dependencies in the skill scripts directory with npm ci --ignore-scripts --no-audit --no-fund.')
  process.exitCode = 1
}
