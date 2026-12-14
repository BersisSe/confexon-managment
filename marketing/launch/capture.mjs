// Drives the demo console in headless Edge and saves dark-theme screenshots to shots/.
// Needs the dev server: npx vite --port 5199
import { spawn } from 'node:child_process'
import { mkdtempSync, mkdirSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const URL_ = 'http://localhost:5199/demo', PORT = 9333
const out = new URL('./shots/', import.meta.url); mkdirSync(out, { recursive: true })
const edge = spawn('C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
  ['--headless=new', '--disable-gpu', '--hide-scrollbars', `--remote-debugging-port=${PORT}`,
    `--user-data-dir=${mkdtempSync(join(tmpdir(), 'cap-'))}`, 'about:blank'])
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
let page
for (let i = 0; i < 50 && !page; i++) {
  await sleep(200)
  try { page = (await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json()).find((t) => t.type === 'page') } catch {}
}
const ws = new WebSocket(page.webSocketDebuggerUrl)
await new Promise((r) => (ws.onopen = r))
let id = 0; const waiting = new Map()
ws.onmessage = (e) => { const m = JSON.parse(e.data); waiting.get(m.id)?.(m) }
const send = (method, params = {}) => new Promise((r) => {
  const n = ++id, timer = setTimeout(() => { console.log('TIMEOUT', method, (params.expression || '').slice(0, 120)); r({}) }, 8000)
  waiting.set(n, (m) => { clearTimeout(timer); r(m) })
  ws.send(JSON.stringify({ id: n, method, params }))
})
const js = async (expression) => (await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true })).result?.result?.value

// tablet portrait: the app supports it and it fills a 9:16 frame
await send('Emulation.setDeviceMetricsOverride', { width: 768, height: 1100, deviceScaleFactor: 2, mobile: false })
const goto = async () => { await send('Page.navigate', { url: URL_ }); await sleep(2500) }
await goto()
await js(`localStorage.setItem('cmd-theme','dark'); localStorage.setItem('locale','en'); localStorage.setItem('cmd-sound','off');
  localStorage.setItem('cmd-practice-v1', JSON.stringify({category:'MUN',committees:[{name:'World Health Organization',topic:'Pandemic preparedness',
  seats:['Turkey','Germany','Japan','Brazil','France','India','Kenya','China','United States','United Kingdom','Canada','Mexico','Egypt','Norway','South Africa','Indonesia','Italy','Spain']}]}))`)
await goto()

const hide = () => js(`(()=>{if(!document.getElementById('cap')){const s=document.createElement('style');s.id='cap';s.textContent='#__vue-devtools-container__,[id^=vue-inspector]{display:none!important}body::after{content:"";position:fixed;left:0;bottom:0;width:1px;height:1px;background:#0f1319;animation:capf .1s steps(2) infinite}@keyframes capf{50%{opacity:.5}}';document.head.append(s)}})()`)
const dump = () => js(`[...document.querySelectorAll('button,input,select,textarea,h1,h2,h3')].filter(e=>e.offsetParent).map(e=>e.tagName[0]+':'+(e.innerText||e.placeholder||e.getAttribute('aria-label')||e.type||'').trim().replace(/\\s+/g,' ')).join(' | ')`)
async function shot(name) { console.log('shot', name)
  await hide(); await js('window.scrollTo(0,0)'); await sleep(350)
  let r
  for (let i = 0; i < 5 && !r?.result?.data; i++) { if (i) await sleep(500); r = await send('Page.captureScreenshot', { format: 'png' }) }
  if (!r.result?.data) throw new Error('screenshot failed: ' + JSON.stringify(r.error))
  writeFileSync(new URL(name + '.png', out), Buffer.from(r.result.data, 'base64'))
}
// click the n-th visible button whose text, label or aria-label matches
async function click(label, n = 0) {
  // real mouse events: parts of the app listen to pointer events, not just click
  const p = await js(`(()=>{const re=new RegExp(${JSON.stringify(label)},'i');const el=[...document.querySelectorAll('button,[role=tab],a')].filter(e=>e.offsetParent&&re.test((e.innerText||'').trim()||e.getAttribute('aria-label')||''))[${n}];if(!el)return null;el.scrollIntoView({block:'nearest'});const r=el.getBoundingClientRect();if(el.closest('nav')||!/^\\^(Turkey|Japan|Brazil|Kenya)/.test(re.source)){el.click();return 'dom'}return [r.x+r.width/2,r.y+r.height/2]})()`)
  const ok = !!p
  if (Array.isArray(p)) for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased'])
    await send('Input.dispatchMouseEvent', { type, x: p[0], y: p[1], button: 'left', clickCount: 1 })
  await sleep(500)
  if (!ok) console.log('NOT FOUND', label, n, '\n', await dump())
  return ok
}
const { run } = await import(new URL('./steps.mjs', import.meta.url))
try { await run({ shot, click, js, sleep, dump, send }) } finally { ws.close(); edge.kill() }
