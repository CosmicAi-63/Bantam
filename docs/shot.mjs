// Screenshots a page with real-time waits (Chrome DevTools Protocol, no dependencies). Usage: node shot.mjs <url> <w> <h> <out.png> [transparent] [waitMs]
import { spawn } from 'node:child_process'
import { writeFileSync } from 'node:fs'
const [url, w, h, out, transparent, wait] = process.argv.slice(2)
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
const port = 9300 + Math.floor(Math.random() * 500)
const proc = spawn(CHROME, ['--headless=new', '--disable-gpu', `--remote-debugging-port=${port}`, '--hide-scrollbars', `--user-data-dir=/tmp/dz-shot-${port}`, 'about:blank'], { stdio: 'ignore' })
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
let targets
for (let i = 0; i < 60; i++) { try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); if (targets.find((t) => t.type === 'page')) break } catch {} await sleep(250) }
const ws = new WebSocket(targets.find((t) => t.type === 'page').webSocketDebuggerUrl)
await new Promise((r) => (ws.onopen = r))
let id = 0; const pending = new Map()
ws.onmessage = (e) => { const m = JSON.parse(e.data); if (m.id && pending.has(m.id)) { pending.get(m.id)(m.result); pending.delete(m.id) } }
const call = (method, params = {}) => new Promise((r) => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify({ id: i, method, params })) })
await call('Emulation.setDeviceMetricsOverride', { width: +w, height: +h, deviceScaleFactor: 2, mobile: false })
if (transparent) await call('Emulation.setDefaultBackgroundColorOverride', { color: { r: 0, g: 0, b: 0, a: 0 } })
await call('Page.enable'); await call('Page.navigate', { url })
await sleep(+(wait || 3500))
const shot = await call('Page.captureScreenshot', { format: 'png', fromSurface: true })
writeFileSync(out, Buffer.from(shot.data, 'base64'))
ws.close(); proc.kill(); process.exit(0)
