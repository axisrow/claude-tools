import { spawnSync } from 'node:child_process'
import { readFileSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { checkAlpha } from './lottie.mjs'

function run(tool, args, input) {
  const { status, stdout, stderr, error } = spawnSync(tool, args, {
    input, maxBuffer: 128 * 1024 * 1024, timeout: 90000,
  })
  if (error) throw error
  if (status !== 0) throw Error(tool + ': ' + stderr.toString().trim().slice(-1000))
  return stdout
}

function ff(args, input) {
  return run('ffmpeg', ['-v', 'error', '-nostdin', '-xerror', ...args], input)
}
function probe(path) {
  return JSON.parse(run('ffprobe', ['-v','error','-count_frames','-show_entries',
    'stream=codec_name,codec_type,width,height,avg_frame_rate,nb_read_frames:stream_tags=alpha_mode:format=duration,size',
    '-of','json',path]).toString())
}
const raw = ['-f','rawvideo','-pixel_format','rgba','-video_size','512x512']
const frameBytes = 512 * 512 * 4

export function readPose(path, side) {
  const buf = readFileSync(path)
  if (buf.readUInt32BE(0) !== 0x89504e47) throw Error('PNG expected: ' + path)
  const width = buf.readUInt32BE(16), height = buf.readUInt32BE(20)
  if (width !== height) throw Error('Use a registered square PNG: ' + path)
  const pixels = ff(['-f','image2pipe','-c:v','png','-i','pipe:0','-frames:v','1',
    '-vf','format=gbrap,premultiply=inplace=1,scale='+side+':'+side+':flags=lanczos,unpremultiply=inplace=1,format=rgba',
    '-f','rawvideo','pipe:1'], buf)
  if (pixels.length !== side * side * 4) throw Error('Cannot decode ' + path)
  checkAlpha(pixels, path)
  return pixels
}

// Round cumulative boundaries so short poses cannot accumulate timing errors.
function samples(timeline, ticks, rate) {
  const time = t => Math.round(t * rate / 60)
  return timeline.map(({id, start}, i) => ({
    id, start: time(start), length: time(timeline[i+1]?.start ?? ticks) - time(start),
  })).filter(p => p.length)
}

function exportGif(poses, recipe, dir) {
  const cues = samples(recipe.timeline, recipe.ticks, 100)
  const pts = cues.slice(1).map((p, i) => cues[i].length + '*gte(N,' + (i+1) + ')').join('+') || '0'
  const graph = "[0:v]settb=1/100,setpts='" + pts + "',split[a][b];" +
    '[a]palettegen=reserve_transparent=1:transparency_color=000000[p];' +
    '[b][p]paletteuse=dither=none:alpha_threshold=128[out]'
  const path = join(dir, 'preview.gif')
  ff([...raw,'-framerate','100','-i','pipe:0','-filter_complex',graph,'-map','[out]',
    '-an','-fps_mode','passthrough','-enc_time_base','1:100','-loop','0',
    '-final_delay',String(cues.at(-1).length),'-gifflags','0',path],
    Buffer.concat(cues.map(c => poses.get(c.id))))
  const {format} = probe(path)
  if (Math.abs(Number(format.duration) - recipe.ticks/60) > 0.011) throw Error('GIF timing mismatch')
  return { bytes: Number(format.size), ms: Math.round(Number(format.duration)*1000) }
}

function exportWebm(poses, recipe, dir) {
  const cues = samples(recipe.timeline, recipe.ticks, 30)
  const frames = cues.flatMap(p => Array(p.length).fill(poses.get(p.id)))
  const input = Buffer.concat(frames)
  const path = join(dir, recipe.name+'.webm')
  let crf
  for (crf of [4, 8, 12, 18, 25, 34, 42, 50]) {
    ff(['-y',...raw,'-framerate','30','-i','pipe:0','-an','-vf',
      'scale=512:512:flags=lanczos+accurate_rnd:out_color_matrix=bt709:out_range=tv,format=yuva420p',
      '-c:v','libvpx-vp9','-colorspace','bt709','-color_range','tv','-color_primaries','bt709',
      '-color_trc','bt709','-deadline','good','-cpu-used','2','-threads','4','-row-mt','1',
      '-auto-alt-ref','0','-lag-in-frames','0','-g',String(frames.length),'-b:v','0','-crf',String(crf),path], input)
    if (statSync(path).size <= 256000) break
  }
  const {streams,format} = probe(path)
  const track = streams[0]
  if (streams.length !== 1 || track.codec_name !== 'vp9' || track.width !== 512 || track.height !== 512 ||
      track.avg_frame_rate !== '30/1' || Number(track.nb_read_frames) !== frames.length ||
      Number(format.size) > 256000 || Math.abs(Number(format.duration) - frames.length/30) > 0.002) {
    throw Error('WebM outside Telegram limits or timing mismatch. Simplify the artwork or shorten the loop.')
  }
  // Native VP9 probing can say yuv420p for a file that really contains alpha.
  const decoded = ff(['-c:v','libvpx-vp9','-i',path,'-vf','alphaextract','-pix_fmt','gray','-f','rawvideo','pipe:1'])
  const plane = 512 * 512
  if (decoded.length !== frames.length*plane) throw Error('Missing WebM alpha frames')
  for (let i=0; i<frames.length; i++) {
    const alpha = decoded.subarray(i*plane, (i+1)*plane)
    if (!alpha.some(p => p < 12) || !alpha.some(p => p > 240)) throw Error('Lost WebM alpha at frame '+i)
  }
  return { bytes: Number(format.size), crf, fps: 30, frames: frames.length,
    ms: Math.round(Number(format.duration) * 1000), alpha: true, cues }
}

function review(poses, dir) {
  const cols = poses.size === 4 ? 2 : Math.min(3, poses.size)
  const graph = '[0:v]scale=160:160:flags=lanczos,format=rgba,split[a][b];' +
    'color=c=0xf3f7fb:s=172x172:r=30,format=rgba[l];color=c=0x17212b:s=172x172:r=30,format=rgba[d];' +
    '[l][a]overlay=6:6:shortest=1:format=rgb[light];[d][b]overlay=6:6:shortest=1:format=rgb[dark];' +
    '[light][dark]hstack,tile='+cols+'x'+Math.ceil(poses.size/cols)+':nb_frames='+poses.size+
    ':color=0x89939b,format=rgb24[o]'
  ff([...raw,'-framerate','30','-i','pipe:0','-filter_complex',graph,'-map','[o]',
    '-frames:v','1','-update','1',join(dir,'review.png')], Buffer.concat([...poses.values()]))
}

export function exportMedia(poses, recipe, dir) {
  for (const buf of poses.values()) if (buf.length !== frameBytes) throw Error('Expected 512 × 512 RGBA')
  const webm = exportWebm(poses, recipe, dir)
  const gif = exportGif(poses, recipe, dir)
  review(poses, dir)
  return { webm, gif, review: [...poses.keys()] }
}
