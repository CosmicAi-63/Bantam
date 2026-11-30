import React, { createContext, useContext, useEffect, useMemo, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Liquid } from 'liquid-gooey'

const SIZES = [{ id: 's', label: 'S', name: 'Small' }, { id: 'm', label: 'M', name: 'Medium' }, { id: 'l', label: 'L', name: 'Large' }]
const FORMATS = [{ id: 'jpeg', label: 'JPG' }, { id: 'png', label: 'PNG' }, { id: 'heic', label: 'HEIC' }, { id: 'webp', label: 'WebP' }]
const TARGETS = [100, 250, 500, 1000, 2000]
const METAS = [
  { id: 'keep', label: 'Keep', name: 'Keep all metadata' },
  { id: 'nogps', label: 'No GPS', name: 'Remove location only' },
  { id: 'strip', label: 'Strip', name: 'Remove all metadata' },
]
const ROOT = [['downsize', 'Downsize'], ['convert', 'Convert format'], ['target', 'Target file size'], ['metadata', 'Metadata'], ['edit', 'Edit: crop, rotate, adjust, annotate']]

// Must match PanelController in Panel.swift: stage size, and room left on the side away from the arc.
const STAGE = { w: 390, h: 280 }
const EDGE = 70
const SPRING = { stiffness: 230, damping: 27 }   // damped: settles without wobble

const ICONS = {
  downsize: <><path d="M4 14h6v6" /><path d="M20 10h-6V4" /><path d="m14 10 7-7" /><path d="m3 21 7-7" /></>,
  convert: <><path d="m8 3-4 4 4 4" /><path d="M4 7h16" /><path d="m16 21 4-4-4-4" /><path d="M20 17H4" /></>,
  target: <><circle cx="12" cy="12" r="9" /><circle cx="12" cy="12" r="5" /><circle cx="12" cy="12" r="1" /></>,
  edit: <><path d="M6 2v14a2 2 0 0 0 2 2h14" /><path d="M18 22V8a2 2 0 0 0-2-2H2" /></>,
  sliders: <><path d="M4 21v-7" /><path d="M4 10V3" /><path d="M12 21v-9" /><path d="M12 8V3" /><path d="M20 21v-5" /><path d="M20 12V3" /><path d="M1 14h6" /><path d="M9 8h6" /><path d="M17 16h6" /></>,
  metadata: <><circle cx="12" cy="12" r="9" /><path d="M12 16v-4" /><path d="M12 8h.01" /></>,
  check: <path d="M20 6 9 17l-5-5" />,
  copy: <><rect x="9" y="9" width="13" height="13" rx="2" /><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1" /></>,
  close: <><path d="M18 6 6 18" /><path d="m6 6 12 12" /></>,
  undo: <><path d="M3 7v6h6" /><path d="M21 17a9 9 0 0 0-15-6.7L3 13" /></>,
}
const Icon = ({ name, size = 18 }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">{ICONS[name]}</svg>
)

const fmtBytes = (b) => {
  if (b == null) return '…'
  if (b < 1024) return `${b} B`
  if (b < 1024 * 1024) return `${Math.round(b / 1024)} KB`
  return `${(b / 1024 / 1024).toFixed(b < 10 * 1024 * 1024 ? 1 : 0)} MB`
}
const fmtKB = (k) => (k >= 1000 ? `${k / 1000} MB` : `${k} KB`)

const send = (msg) => {
  if (window.webkit?.messageHandlers?.dz) window.webkit.messageHandlers.dz.postMessage(msg)
  else console.log('→ native', msg)
}

const isDark = () => window.matchMedia('(prefers-color-scheme: dark)').matches
const SHADOW = () => isDark()
  ? '0 4px 12px rgba(0,0,0,.45), 0 1px 2px rgba(0,0,0,.35)'
  : '0 4px 14px rgba(0,0,0,.3), 0 1px 3px rgba(0,0,0,.25), 0 0 0 1px rgba(0,0,0,.12)'

// ---- layout: every level fans out from the bubble before it --------------------------------
const rad = (d) => (d * Math.PI) / 180
const arc = (n, r, step) => Array.from({ length: n }, (_, i) => {
  const a = rad(-90 + (i - (n - 1) / 2) * step)
  return { x: Math.round(Math.cos(a) * r), y: Math.round(Math.sin(a) * r) }
})
// n points around the direction `from → p`, `step` degrees apart, radius r from p
const branch = (from, p, n, step, r) => {
  const base = (Math.atan2(p.y - from.y, p.x - from.x) * 180) / Math.PI
  return Array.from({ length: n }, (_, i) => {
    const a = rad(base + (i - (n - 1) / 2) * step)
    return { x: Math.round(p.x + Math.cos(a) * r), y: Math.round(p.y + Math.sin(a) * r) }
  })
}
const ORIGIN = { x: 0, y: 0 }
const INNER = arc(5, 60, 40)
const FROM = { downsize: INNER[0], convert: INNER[1], target: INNER[2], metadata: INNER[3] }
const OUTER = {
  downsize: branch(ORIGIN, INNER[0], 3, 46, 62),
  convert: branch(ORIGIN, INNER[1], 4, 42, 64),
  target: branch(ORIGIN, INNER[2], 5, 38, 66),
  metadata: branch(ORIGIN, INNER[3], 4, 40, 64),
}
// ✓ and copy fan out from the option that was just clicked
const actionsFor = (sel) => branch(FROM[sel.level], OUTER[sel.level][sel.idx], 2, 46, 48)

const Org = createContext({ x: STAGE.w / 2, y: STAGE.h - EDGE, flip: false })

// One bubble. x/y are offsets from the file; they mirror vertically when the menu is flipped.
function Blob({ w, h = w, show, x = 0, y = 0, from, delay = 0, className = '', children, onClick, title }) {
  const { x: ox, y: oy, flip } = useContext(Org)
  const box = { position: 'absolute', left: ox - w / 2, top: oy - h / 2, width: w, height: h }
  const py = show ? y : (from?.y ?? 0)
  return (
    <Liquid.Item x={show ? x : (from?.x ?? 0)} y={flip ? -py : py} scale={show ? 1 : 0.01} transition={SPRING} delay={delay} style={box}>
      <div className={`blob ${className}`} style={{ position: 'relative', width: '100%', height: '100%' }} onClick={onClick} title={title}>{children}</div>
    </Liquid.Item>
  )
}

// One shared tooltip for the whole panel. Any element with a title/data-tip gets it.
function Tooltip({ flip }) {
  const ref = useRef(), txt = useRef()
  useEffect(() => {
    const tt = ref.current
    let cur = null
    const hide = () => { cur = null; tt.dataset.show = 'false' }
    const over = (e) => {
      const t = e.target.closest?.('[data-tip],[title]')
      if (!t) { if (cur) hide(); return }
      if (t.hasAttribute('title')) { t.dataset.tip = t.getAttribute('title'); t.removeAttribute('title') }
      if (t === cur) return
      cur = t
      txt.current.textContent = t.dataset.tip
      const w = txt.current.offsetWidth + 18, h = tt.offsetHeight || 24
      const r = t.getBoundingClientRect()
      const x = Math.max(4, Math.min(STAGE.w - w - 4, r.left + r.width / 2 - w / 2))
      const y = flip ? Math.min(STAGE.h - h - 4, r.bottom + 6) : Math.max(4, r.top - h - 6)
      tt.style.width = w + 'px'
      tt.style.setProperty('--tt-x', x + 'px'); tt.style.setProperty('--tt-y', y + 'px')
      tt.dataset.show = 'true'
    }
    document.addEventListener('mouseover', over)
    document.addEventListener('mousedown', hide)
    document.addEventListener('mouseleave', hide)
    return () => { document.removeEventListener('mouseover', over); document.removeEventListener('mousedown', hide); document.removeEventListener('mouseleave', hide) }
  }, [flip])
  return <div ref={ref} className={`tt ${flip ? 'flip' : ''}`} data-show="false" role="tooltip" aria-hidden="true"><span ref={txt} style={{ whiteSpace: 'nowrap' }} /></div>
}

function App() {
  const [files, setFiles] = useState(null)
  const [org, setOrg] = useState({ x: STAGE.w / 2, y: STAGE.h - EDGE, flip: false })
  const [open, setOpen] = useState(false)
  const [level, setLevel] = useState(null)          // which sub-menu is open
  const [op, setOp] = useState(null)                // chosen operation: downsize | convert | target | null
  const [sel, setSel] = useState(null)              // the option last clicked: { level, idx }
  const [preset, setPreset] = useState('m')
  const [targetKB, setTargetKB] = useState(500)
  const [format, setFormat] = useState('jpeg')
  const [meta, setMeta] = useState('keep')
  const [phase, setPhase] = useState('pick')        // pick | confirm | working | done | undone | error | empty
  const [est, setEst] = useState({})
  const [progress, setProgress] = useState(null)
  const [result, setResult] = useState(null)
  const [error, setError] = useState('')
  const settingsRef = useRef()

  const base = op === 'target' ? { mode: 'target', targetKB, format: 'same' }
    : op === 'convert' ? { mode: 'preset', preset: 'o', format }
    : op === 'downsize' ? { mode: 'preset', preset, format: 'same' }
    : { mode: 'preset', preset: 'o', format: 'same' }     // metadata only: keep size and format
  const settings = { ...base, meta }
  settingsRef.current = settings
  const ready = op !== null || meta !== 'keep'

  useEffect(() => {
    window.dz = {
      receive(m) {
        if (m.type === 'init') {
          setFiles(m.files)
          setOrg({ x: m.origin?.x ?? STAGE.w / 2, y: m.origin?.y ?? STAGE.h - EDGE, flip: !!m.flip })
          setPhase(m.files.length ? 'pick' : 'empty')
          setEst({}); setLevel(null); setOp(null); setSel(null); setMeta('keep'); setResult(null); setError('')
          setOpen(false)
          setTimeout(() => setOpen(true), 60)
          if (m.files.length) send({ type: 'estimate', format: 'same' })
        } else if (m.type === 'estimates') setEst((e) => ({ ...e, [m.format]: m.sizes }))
        else if (m.type === 'progress') setProgress(m)
        else if (m.type === 'done') { setResult(m); setPhase('done') }
        else if (m.type === 'mockstate') { setLevel(m.level ?? null); if (m.sel) { setSel(m.sel); if (m.sel.level !== 'metadata') setOp(m.sel.level) } if (m.preset) setPreset(m.preset); if (m.format) setFormat(m.format); if (m.meta) setMeta(m.meta) }   // docs screenshots only
        else if (m.type === 'undone') setPhase('undone')
        else if (m.type === 'error') { setError(m.message); setPhase('error') }
      },
    }
    send({ type: 'ready' })
  }, [])

  useEffect(() => { send({ type: 'keepopen', value: phase === 'pick' || phase === 'confirm' ? ready : false }) }, [ready, phase])

  const count = files?.length ?? 0
  const total = useMemo(() => (files || []).reduce((a, f) => a + f.bytes, 0), [files])
  const sizes = est.same || {}

  const estimate = op === 'downsize' ? sizes[preset]
    : op === 'target' ? Math.min(total, targetKB * 1024 * count) : null
  const metaNote = meta === 'nogps' ? 'location removed' : meta === 'strip' ? 'metadata removed' : ''

  const apply = (how) => {
    setPhase('working'); setProgress({ done: 0, total: count })
    send({ type: 'apply', how, settings: settingsRef.current })
  }
  const close = () => send({ type: 'cancel' })

  useEffect(() => {
    const onKey = (e) => {
      if (e.key === 'Escape') { phase === 'confirm' ? setPhase('pick') : close(); return }
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z') { e.preventDefault(); send({ type: 'undo' }); return }
      if (e.key === 'Enter' && phase === 'pick' && ready) setPhase('confirm')
      else if (e.key === 'Enter' && phase === 'confirm') apply('replace')
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [phase, ready])

  useEffect(() => {
    if (phase === 'done' || phase === 'undone') { const t = setTimeout(close, 5000); return () => clearTimeout(t) }
  }, [phase])

  if (!files) return null
  const picking = phase === 'pick' && open
  const card = phase !== 'pick' && open
  const toggle = (l) => setLevel(level === l ? null : l)
  const pick = (lv, idx, fn) => () => { fn(); setSel({ level: lv, idx }); if (lv !== 'metadata') setOp(lv) }

  // confirm bubbles hang off the clicked option, only while that option's menu is open
  const showActions = picking && ready && sel && level === sel.level
  const acts = sel ? actionsFor(sel) : [ORIGIN, ORIGIN]
  const actFrom = sel ? OUTER[sel.level][sel.idx] : ORIGIN

  return (
    <Org.Provider value={org}>
      <div className="stage" style={{ width: STAGE.w, height: STAGE.h }}>
        <Liquid blur={7} contrast={22} fill="var(--surface)" shadow={SHADOW()} style={{ width: STAGE.w, height: STAGE.h }}
          onClick={(e) => { if (phase !== 'working' && !e.target.closest('.blob')) close() }}>

          {/* level 1: what to do */}
          {ROOT.map(([id, name], i) => (
            <Blob key={id} w={40} show={picking} {...INNER[i]} delay={i * 12} title={name}
              className={`ic ${level === id ? 'sel' : ''}`} onClick={() => (id === 'edit' ? send({ type: 'editor' }) : toggle(id))}>
              <Icon name={id} />
            </Blob>
          ))}

          {/* level 2: options fan out from the tapped icon */}
          {SIZES.map((s, i) => (
            <Blob key={s.id} w={48} show={picking && level === 'downsize'} {...OUTER.downsize[i]} from={FROM.downsize} delay={i * 14} title={s.name}
              className={`opt ${op === 'downsize' && preset === s.id ? 'sel' : ''}`} onClick={pick('downsize', i, () => setPreset(s.id))}>
              <div className="tag">{s.label}</div>
              <div className="val">{fmtBytes(sizes[s.id])}</div>
            </Blob>
          ))}
          {FORMATS.map((f, i) => (
            <Blob key={f.id} w={42} show={picking && level === 'convert'} {...OUTER.convert[i]} from={FROM.convert} delay={i * 14} title={`Convert to ${f.label}`}
              className={`opt ${op === 'convert' && format === f.id ? 'sel' : ''}`} onClick={pick('convert', i, () => setFormat(f.id))}>
              <div className="val">{f.label}</div>
            </Blob>
          ))}
          {TARGETS.map((k, i) => (
            <Blob key={k} w={40} show={picking && level === 'target'} {...OUTER.target[i]} from={FROM.target} delay={i * 14} title={`Under ${fmtKB(k)} each`}
              className={`opt ${op === 'target' && targetKB === k ? 'sel' : ''}`} onClick={pick('target', i, () => setTargetKB(k))}>
              <div className="val">{fmtKB(k)}</div>
            </Blob>
          ))}
          {METAS.map((m, i) => (
            <Blob key={m.id} w={44} show={picking && level === 'metadata'} {...OUTER.metadata[i]} from={FROM.metadata} delay={i * 14} title={m.name}
              className={`opt ${meta === m.id && (meta !== 'keep' || sel?.level === 'metadata') ? 'sel' : ''}`} onClick={pick('metadata', i, () => setMeta(m.id))}>
              <div className="val">{m.label}</div>
            </Blob>
          ))}

          <Blob w={44} show={picking && level === 'metadata'} {...OUTER.metadata[3]} from={FROM.metadata} delay={3 * 14} title="Advanced: view and edit all metadata"
            className="ic" onClick={() => send({ type: 'advanced' })}>
            <Icon name="sliders" size={16} />
          </Blob>

          {/* level 3: confirm, next to the option just clicked */}
          <Blob w={38} show={showActions} {...acts[0]} from={actFrom} className="ic go" title="Replace originals" onClick={() => setPhase('confirm')}>
            <Icon name="check" />
          </Blob>
          <Blob w={38} show={showActions} {...acts[1]} from={actFrom} delay={14} className="ic" title="Save a copy next to the original" onClick={() => apply('copy')}>
            <Icon name="copy" />
          </Blob>

          {/* message card: confirm, progress, result, errors */}
          <Blob w={206} h={92} show={card} x={0} y={-84} className="card">
            {phase === 'empty' && <div className="msg">Select images in Finder first</div>}
            {phase === 'confirm' && <>
              <div className="msg">Replace {count} {count === 1 ? 'original' : 'originals'}?</div>
              <div className="note">{[estimate != null ? `${fmtBytes(total)} → ≈ ${fmtBytes(estimate)}` : '', metaNote, 'undo kept 24 h'].filter(Boolean).join(' · ')}</div>
              <div className="btns">
                <button className="btn" onClick={() => setPhase('pick')} title="Back"><Icon name="close" size={14} /></button>
                <button className="btn go" title="Replace originals" onClick={() => apply('replace')}><Icon name="check" size={14} />Replace</button>
              </div>
            </>}
            {phase === 'working' && <>
              <div className="msg">Working…</div>
              <div className="note">{progress ? `${progress.done} of ${progress.total}` : ''}</div>
            </>}
            {phase === 'done' && result && <>
              <div className="msg">Saved {fmtBytes(Math.max(0, result.before - result.after))}</div>
              <div className="note">{fmtBytes(result.before)} → {fmtBytes(result.after)}{result.failed ? ` · ${result.failed} failed` : ''}</div>
              <div className="btns">
                <button className="btn" onClick={() => send({ type: 'undo' })} title="Undo (⌘Z)"><Icon name="undo" size={14} />Undo</button>
                <button className="btn go" onClick={close} title="Done"><Icon name="check" size={14} /></button>
              </div>
            </>}
            {phase === 'undone' && <>
              <div className="msg">Restored originals</div>
              <div className="btns"><button className="btn go" title="Done" onClick={close}><Icon name="check" size={14} /></button></div>
            </>}
            {phase === 'error' && <>
              <div className="msg">Something went wrong</div>
              <div className="note">{error}</div>
              <div className="btns"><button className="btn" title="Close" onClick={close}><Icon name="close" size={14} /></button></div>
            </>}
          </Blob>
        </Liquid>
        <Tooltip flip={org.flip} />
      </div>
    </Org.Provider>
  )
}

createRoot(document.getElementById('root')).render(<App />)

// Browser preview without the native app: add ?mock (and &flip) to the URL.
if (!window.webkit && location.search.includes('mock')) {
  setTimeout(() => {
    const flip = location.search.includes('flip')
    window.dz.receive({ type: 'init', flip, origin: { x: STAGE.w / 2, y: flip ? EDGE : STAGE.h - EDGE },
      files: [{ name: 'a.heic', bytes: 3400000 }, { name: 'b.jpg', bytes: 5100000 }, { name: 'c.png', bytes: 2200000 }] })
    window.dz.receive({ type: 'estimates', format: 'same', sizes: { s: 1100000, m: 2300000, l: 3900000 } })
    const q = new URLSearchParams(location.search), lv = q.get('level')
    if (lv) setTimeout(() => window.dz.receive({ type: 'mockstate', level: lv, sel: q.get('pick') != null ? { level: lv, idx: +q.get('pick') } : null, preset: q.get('preset') || undefined, format: q.get('format') || undefined, meta: q.get('meta') || undefined }), 450)
  }, 50)
}
