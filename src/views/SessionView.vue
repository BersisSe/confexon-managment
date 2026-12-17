<script setup lang="ts">
import CountryFlag from '@/components/CountryFlag.vue'
import { ArrowLeft, ArrowRight, Undo2, ChevronDown, Trash2, Bell, BellOff, Minus, Plus, X } from 'lucide-vue-next'
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch, type Ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { supabase } from '@/lib/supabase'
import { useAuth } from '@/stores/auth'
import { db, offlineOnly, flush, dismissRejected, onLocal, online, pending, rejected, syncing, writes, type Op } from '@/lib/db'
import { canUndo, clearUndo, lastLabel, pushUndo, undoLast } from '@/lib/undo'
import { soundOn, toggleSound } from '@/lib/alerts'
import * as ops from '@/lib/speakerOps'
import { fmt, left } from '@/lib/time'
import MotionsTab from '@/components/MotionsTab.vue'
import CaucusPanel from '@/components/CaucusPanel.vue'
import VoteTab from '@/components/VoteTab.vue'
import ThemeToggle from '@/components/ThemeToggle.vue'
import { preloadFlags } from '@/lib/countryCode'
import { uniqueDelegates } from '@/lib/delegates'
import { ask } from '@/lib/confirm'
import LoadingScreen from '@/components/LoadingScreen.vue'
import RollCall from '@/components/RollCall.vue'
import OpeningSpeech from '@/components/OpeningSpeech.vue'
import SpeakerAdd from '@/components/SpeakerAdd.vue'
import SpeakerStage from '@/components/SpeakerStage.vue'
import { confetti } from '@/lib/confetti'
import PracticeSetup from '@/components/PracticeSetup.vue'
import type { Ballot, Delegate, Motion, Speaker, Status, Vote } from '@/lib/types'
import { getLocal, saveLocal, type LocalCommittee } from '@/lib/local'

interface Sess { id: string; title: string; agenda: string | null; speaker_seconds: number; status: string; official?: boolean }

const { t } = useI18n()
const route = useRoute()
const auth = useAuth()
const isDemo = route.name === 'demo'
const isLocal = route.name === 'local'
// Neither of these may reach the server.
const serverless = isDemo || isLocal
if (serverless) offlineOnly.holders++
const router = useRouter()
const committeeId = isDemo ? 'demo' : (route.params.id as string)
let local: LocalCommittee | null = null

const committeeName = ref('')
const delegates = ref<Delegate[]>([])
const session = ref<Sess | null>(null)
const attendance = ref<Record<string, Status>>({})
const speakers = ref<Speaker[]>([])
const motions = ref<Motion[]>([])
const votes = ref<Vote[]>([])
const ballots = ref<Ballot[]>([])
const manage = ref(false)
const full = ref(!!document.fullscreenElement)
function toggleFull() {
  if (document.fullscreenElement) document.exitFullscreen()
  else document.documentElement.requestFullscreen?.()
}
const onFull = () => (full.value = !!document.fullscreenElement)
const tab = ref<'gsl' | 'motions' | 'mod' | 'unmod' | 'single' | 'vote'>('gsl')
const loading = ref(true)
const error = ref('')
// The session was closed elsewhere (another device, or the idle clean-up).
const endedElsewhere = ref(false)
const panel = ref<'' | 'roll' | 'agenda' | 'yield' | 'opening' | 'choose'>('')
const agendaDraft = ref('')
const secondsDraft = ref(90)
const settingsOpen = ref(false)
const applyCurrent = ref(true)
const secInput = ref<HTMLInputElement | null>(null)
const presets = [30, 45, 60, 90, 120]
const now = ref(Date.now())
const rt = ref('')
let tick: ReturnType<typeof setInterval>
let channel: ReturnType<typeof supabase.channel> | null = null
let offLocal: (() => void) | null = null

// Every roster row, so older records pointing at a hidden duplicate still resolve.
const allDelegates = ref<Delegate[]>([])
const byId = computed(() => Object.fromEntries(allDelegates.value.map((d) => [d.id, d])))
const country = (id: string | null | undefined) => (id ? byId.value[id]?.country ?? '—' : '')
const counts = computed(() => {
  const v = delegates.value.map((d) => attendance.value[d.id]).filter(Boolean)
  return {
    present: v.filter((s) => s === 'present').length,
    voting: v.filter((s) => s === 'present_voting').length,
    absent: delegates.value.length - v.filter((s) => s !== 'absent').length,
  }
})
const rolled = computed(() => Object.keys(attendance.value).length > 0)
const queue = computed(() => speakers.value.filter((s) => s.list === 'gsl' && !s.finished_at).sort((a, b) => a.position - b.position))
const current = computed(() => queue.value[0] ?? null)
const upcoming = computed(() => queue.value.slice(1))
const presentDelegates = computed(() => delegates.value.filter((d) => attendance.value[d.id] && attendance.value[d.id] !== 'absent'))
// GSL opens on the list builder until "start speeches" (or a speech already under way).
const gslReady = ref(false)
const gslSetup = computed(() => {
  if (gslReady.value) return false
  const underWay = speakers.value.some((s) => s.list === 'gsl' && (s.finished_at || s.running_since || s.elapsed_ms > 0))
  return !(queue.value.length && underWay)
})
const yieldTargets = computed(() =>
  delegates.value.filter((d) => attendance.value[d.id] && attendance.value[d.id] !== 'absent' && d.id !== current.value?.delegate_id),
)

const speakSeconds = computed(() => session.value?.speaker_seconds ?? 90)
const remainingNum = computed(() =>
  current.value
    ? left(current.value.duration_seconds * 1000, current.value.elapsed_ms, current.value.running_since, now.value)
    : speakSeconds.value * 1000,
)
const totalFmt = computed(() => fmt((current.value?.duration_seconds ?? speakSeconds.value) * 1000))

// ---- connection state (weak wifi) ----
const netState = computed<'ok' | 'offline' | 'reconnecting' | 'syncing'>(() => {
  if (!online.value) return 'offline'
  if (pending.value.length) return 'syncing'
  if (rt.value && rt.value !== 'SUBSCRIBED') return 'reconnecting'
  return 'ok'
})

// ---- session flow: roll call -> debate. Opening speeches (once per committee) are
// started from the top bar whenever the chair wants them. ----
// Progress only matters on the chair's own device, so it stays in localStorage.
type Flag = 'roll_done' | 'opening_done'
// Roll call is per session; opening speeches happen once per committee.
const flagKey = (kind: Flag) => `cmd-${kind}-${kind === 'roll_done' ? session.value!.id : committeeId}`
const readFlag = (kind: Flag) => {
  try { return localStorage.getItem(flagKey(kind)) === '1' } catch { return false }
}
function writeFlag(kind: Flag, on: boolean) {
  ;(kind === 'roll_done' ? rollDone : openingDone).value = on
  try {
    if (on) localStorage.setItem(flagKey(kind), '1')
    else localStorage.removeItem(flagKey(kind))
  } catch { /* storage unavailable */ }
}
const rollDone = ref(false)
const openingDone = ref(false)
const spokenBefore = ref<string[]>([])
const phase = computed(() => (!rollDone.value ? 'roll' : 'main'))
function finishOpening() {
  panel.value = ''
  mark('opening_done', t('opening.undoEnd'))
}

async function fetchFlow() {
  const { data, error } = await supabase.from('cmd_speakers').select('session_id, delegate_id, cmd_sessions!inner(committee_id)')
    .eq('cmd_sessions.committee_id', committeeId).eq('list', 'single').is('motion_id', null).not('finished_at', 'is', null)
  return error ? null : { spoken: data }
}

function mark(kind: Flag, label: string) {
  writeFlag(kind, true)
  pushUndo(label, () => writeFlag(kind, false))
}
function finishRoll() {
  const first = !rollDone.value
  panel.value = first && !openingDone.value ? 'choose' : ''
  if (first) mark('roll_done', t('roll.undo'))
}

// A new session starts with the roll call of the last one that had any.
async function carryAttendance(sid: string) {
  const { data: last } = await supabase.from('cmd_sessions').select('id')
    .eq('committee_id', committeeId).neq('id', sid).order('started_at', { ascending: false }).limit(5)
  if (!last?.length) return
  const ids = last.map((x) => x.id)
  const { data: rows } = await supabase.from('cmd_attendance').select('session_id, delegate_id, status').in('session_id', ids)
  const from = ids.find((id) => rows?.some((r) => r.session_id === id))
  if (!from) return
  const copy = rows!.filter((r) => r.session_id === from).map((r) => ({ session_id: sid, delegate_id: r.delegate_id, status: r.status }))
  await db.upsert('cmd_attendance', copy, 'session_id,delegate_id')
}

// ---- self-made committees: the whole state lives in this browser ----
function loadLocal() {
  local = getLocal(committeeId, auth.session!.user.id)
  if (!local) { router.replace({ name: 'committees' }); return }
  committeeName.value = local.name
  allDelegates.value = delegates.value = local.delegates
  preloadFlags(local.delegates.map((x) => x.country))
  attendance.value = local.attendance
  speakers.value = local.speakers
  motions.value = local.motions
  votes.value = local.votes
  ballots.value = local.ballots
  spokenBefore.value = local.spoken
  session.value = local.session
  if (session.value) {
    agendaDraft.value = session.value.agenda ?? ''
    secondsDraft.value = session.value.speaker_seconds
    rollDone.value = readFlag('roll_done')
  }
  openingDone.value = readFlag('opening_done')
  watch([session, attendance, speakers, motions, votes, ballots], persist, { deep: true })
}
function persist() {
  if (!local) return
  Object.assign(local, {
    session: session.value, attendance: attendance.value, speakers: speakers.value,
    motions: motions.value, votes: votes.value, ballots: ballots.value,
  })
  // With no session open, the last roll call is kept for the next one.
  if (!session.value) local.attendance = lastAttendance
  error.value = saveLocal(local) ? '' : t('local.saveFailed')
}
let lastAttendance: Record<string, Status> = {}
// Called before a session is cleared from the screen.
function keepHistory() {
  if (!local) return
  lastAttendance = attendance.value
  const spoke = speakers.value.filter((s) => s.list === 'single' && !s.motion_id && s.finished_at).map((s) => s.delegate_id)
  local.spoken = [...new Set([...local.spoken, ...spoke])]
}
function startLocal() {
  const keep = local!.attendance
  resetState()
  endedElsewhere.value = false
  attendance.value = { ...keep }
  spokenBefore.value = local!.spoken
  openingDone.value = readFlag('opening_done')
  session.value = {
    id: crypto.randomUUID(), title: local!.name, agenda: local!.topic || null,
    speaker_seconds: 90, status: 'open', official: true,
  }
  agendaDraft.value = local!.topic
  secondsDraft.value = 90
}

// ---- optimistic local state ----
type Row = Record<string, unknown>
const hit = (r: Row, m?: Record<string, unknown>) => !m || Object.entries(m).every(([k, v]) => r[k] === v)
function applyArr<T extends Row>(list: Ref<T[]>, op: Op, key: string[] = ['id']) {
  const rows = (Array.isArray(op.payload) ? op.payload : [op.payload]) as T[]
  if (op.kind === 'insert') list.value = [...list.value.filter((r) => !rows.some((n) => n.id === r.id)), ...rows]
  else if (op.kind === 'upsert') {
    const next = [...list.value]
    for (const row of rows) {
      const i = next.findIndex((r) => key.every((k) => r[k] === row[k]))
      if (i >= 0) next[i] = { ...next[i], ...row }
      else next.push(row)
    }
    list.value = next
  } else if (op.kind === 'update') list.value = list.value.map((r) => (hit(r, op.match) ? { ...r, ...(op.payload as Row) } : r))
  else list.value = list.value.filter((r) => !hit(r, op.match))
}
function applyLocal(op: Op) {
  if (!session.value) return
  now.value = Date.now() // redraw timers on the action itself, not on the next tick
  switch (op.table) {
    case 'cmd_speakers': return applyArr(speakers as Ref<Row[]>, op)
    case 'cmd_motions': return applyArr(motions as Ref<Row[]>, op)
    case 'cmd_votes': return applyArr(votes as Ref<Row[]>, op)
    case 'cmd_ballots': return applyArr(ballots as Ref<Row[]>, op, ['vote_id', 'delegate_id'])
    case 'cmd_attendance': {
      const next = { ...attendance.value }
      if (op.kind === 'delete') delete next[op.match?.delegate_id as string]
      else for (const r of (Array.isArray(op.payload) ? op.payload : [op.payload]) as Row[]) next[r.delegate_id as string] = r.status as Status
      attendance.value = next
      return
    }
    case 'cmd_sessions':
      if (op.kind === 'update' && op.match?.id === session.value.id) session.value = { ...session.value, ...(op.payload as Partial<Sess>) }
  }
}

async function loadSession() {
  const { data } = await supabase
    .from('cmd_sessions').select('*')
    .eq('committee_id', committeeId).eq('status', 'open').order('started_at', { ascending: false }).limit(1)
  session.value = data?.[0] ?? null
  if (!session.value) return
  agendaDraft.value = session.value.agenda ?? ''
  secondsDraft.value = session.value.speaker_seconds
  await refreshAll()
  for (const op of pending.value) applyLocal(op) // changes made offline that have not synced yet
  subscribe()
  flush()
}

function subscribe() {
  if (channel || !session.value) return
  const sid = session.value.id
  const f = (table: string, col = 'session_id') => ({ event: '*', schema: 'public', table, filter: `${col}=eq.${sid}` }) as const
  channel = supabase.channel(`cmd-${sid}`)
    .on('postgres_changes', f('cmd_attendance'), reload)
    .on('postgres_changes', f('cmd_speakers'), reload)
    .on('postgres_changes', f('cmd_sessions', 'id'), reload)
    .on('postgres_changes', f('cmd_motions'), reload)
    .on('postgres_changes', f('cmd_votes'), reload)
    .on('postgres_changes', { event: '*', schema: 'public', table: 'cmd_ballots' }, reload)
    .subscribe((status) => { rt.value = status })
}

async function refreshAll() {
  const sid = session.value?.id
  if (!sid || serverless) return
  const seen = writes.count
  const [a, s, m, v, sess, b, flow] = await Promise.all([
    supabase.from('cmd_attendance').select('delegate_id, status').eq('session_id', sid),
    supabase.from('cmd_speakers').select('*').eq('session_id', sid),
    supabase.from('cmd_motions').select('*').eq('session_id', sid).order('created_at'),
    supabase.from('cmd_votes').select('*').eq('session_id', sid).order('created_at'),
    supabase.from('cmd_sessions').select('*').eq('id', sid).single(),
    supabase.from('cmd_ballots').select('vote_id, delegate_id, choice, cmd_votes!inner(session_id)').eq('cmd_votes.session_id', sid),
    fetchFlow(),
  ])
  if (a.error || s.error || m.error || v.error) return // offline: keep what we have
  // Something was changed here while we were reading: this snapshot is stale.
  if (session.value?.id !== sid) return
  if (writes.count !== seen || writes.inFlight) return reload()
  attendance.value = Object.fromEntries((a.data ?? []).map((r) => [r.delegate_id, r.status as Status]))
  speakers.value = (s.data ?? []) as Speaker[]
  motions.value = (m.data ?? []) as Motion[]
  votes.value = (v.data ?? []) as Vote[]
  if (!b.error) ballots.value = (b.data ?? []) as unknown as Ballot[]
  if (sess.data?.status === 'closed') return leaveSession()
  if (sess.data) session.value = sess.data
  rollDone.value = readFlag('roll_done')
  openingDone.value = readFlag('opening_done')
  if (flow) {
    spokenBefore.value = flow.spoken.filter((x) => x.session_id !== sid).map((x) => x.delegate_id)
  }
}

// Many changes arrive in bursts (each of our own writes echoes back): fetch once.
let reloadTimer: ReturnType<typeof setTimeout>
function reload() {
  clearTimeout(reloadTimer)
  reloadTimer = setTimeout(() => { if (!pending.value.length) refreshAll() }, 350)
}

// Reconcile with the server once the outbox has drained or the socket is back.
watch(() => pending.value.length, (n, o) => { if (o > 0 && n === 0) refreshAll() })
watch(() => rejected.value.length, (n, o) => { if (n > o) reload() })
watch(rt, (s, o) => { if (s === 'SUBSCRIBED' && o) { flush(); refreshAll() } })

const ylClose = ref<HTMLButtonElement | null>(null)
watch(panel, async (v) => {
  if (v !== 'yield') return
  await nextTick()
  ylClose.value?.focus()
})

// The bottom menu gets out of the way by itself. It comes back when the mouse goes
// down to the bottom edge or the wheel scrolls down. Touch screens keep it visible.
const noHover = window.matchMedia('(hover: none), (pointer: coarse)').matches
const menuShown = ref(true)
const menuEl = ref<HTMLElement | null>(null)
let menuTimer: ReturnType<typeof setTimeout>
function hideMenuSoon() {
  clearTimeout(menuTimer)
  if (noHover) return
  menuTimer = setTimeout(() => {
    // Stay while the pointer rests on it or the keyboard is inside it.
    if (menuEl.value?.matches(':hover') || menuEl.value?.querySelector(':focus-visible')) return hideMenuSoon()
    menuShown.value = false
  }, 2000)
}
function showMenu() {
  menuShown.value = true
  hideMenuSoon()
}
function onPointerMove(e: PointerEvent) {
  if (e.clientY > window.innerHeight - 110) showMenu()
}
function onWheel(e: WheelEvent) {
  if (e.deltaY > 0) showMenu()
}
onMounted(() => {
  window.addEventListener('pointermove', onPointerMove)
  window.addEventListener('wheel', onWheel, { passive: true })
  hideMenuSoon()
})
onBeforeUnmount(() => {
  window.removeEventListener('pointermove', onPointerMove)
  window.removeEventListener('wheel', onWheel)
  clearTimeout(menuTimer)
})
// The countdown starts when the menu first appears, not while roll call is up.
watch(phase, (v) => { if (v === 'main') showMenu() })
// Something is waiting in a tab: shown on the button while the menu is hidden.
const attention = computed(() =>
  motions.value.some((x) => x.status === 'active' || x.status === 'pending') || votes.value.some((x) => x.status === 'open'),
)

// With no agenda adopted, the header says what the committee is doing instead.
const stageName = computed(() => {
  if (phase.value === 'roll' || panel.value === 'roll') return t('session.attendance')
  if (panel.value === 'opening') return t('opening.title')
  if (tab.value === 'gsl') return 'General Speakers’ List'
  if (tab.value === 'motions' || tab.value === 'vote') return t('session.tabs.' + tab.value)
  return t('modes.kind.' + tab.value)
})

// Leaving a screen stops its clock, so no time runs out of sight.
function pauseTimers() {
  for (const s of speakers.value) if (s.running_since && !s.finished_at) ops.toggleTimer(s)
  for (const m of motions.value) {
    if (!m.running_since) continue
    const elapsed = m.elapsed_ms + Math.max(0, Date.now() - new Date(m.running_since).getTime())
    db.update('cmd_motions', { elapsed_ms: elapsed, running_since: null }, { id: m.id })
  }
}
watch(tab, pauseTimers)

// Empties the waiting list on request. Finished speeches stay on record.
async function clearGsl() {
  const rows = queue.value.map((x) => ({ ...x, running_since: null, elapsed_ms: ops.elapsedNow(x) }))
  if (!rows.length) return
  const ok = await ask({ title: t('session.clearConfirm', { n: rows.length }), text: t('session.clearHelp'), yes: t('session.clear'), danger: true })
  if (!ok) return
  const wasReady = gslReady.value
  gslReady.value = false
  panel.value = ''
  for (const row of rows) db.remove('cmd_speakers', { id: row.id })
  pushUndo(t('undo.resetList'), () => {
    for (const row of rows) db.insert('cmd_speakers', row)
    gslReady.value = wasReady
  })
}
watch(() => panel.value === 'roll' || panel.value === 'opening', pauseTimers)

// The top panel opens while the pointer (or keyboard focus) is on the slim bar.
const headOpen = ref(false)
let headTimer: ReturnType<typeof setTimeout>
function openHead() {
  clearTimeout(headTimer)
  headOpen.value = true
}
// A short grace period, so slipping off the edge does not slam it shut.
function closeHead(delay = 250) {
  clearTimeout(headTimer)
  headTimer = setTimeout(() => (headOpen.value = false), delay)
}
function onHeadBlur(e: FocusEvent) {
  if (!(e.currentTarget as HTMLElement).contains(e.relatedTarget as Node)) closeHead()
}
// Touch has no hover: tapping the bar toggles the panel, tapping outside closes it.
const headEl = ref<HTMLElement | null>(null)
function onOutsideTap(e: PointerEvent) {
  if (headOpen.value && !headEl.value?.contains(e.target as Node)) closeHead(0)
}
onMounted(() => { if (noHover) document.addEventListener('pointerdown', onOutsideTap) })
onBeforeUnmount(() => {
  document.removeEventListener('pointerdown', onOutsideTap)
  clearTimeout(headTimer)
})

function onKey(e: KeyboardEvent) {
  const el = e.target as HTMLElement | null
  if (el && ['INPUT', 'TEXTAREA', 'SELECT'].includes(el.tagName)) return
  if (e.key === 'Escape' && panel.value === 'yield') panel.value = ''
  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'z') { e.preventDefault(); undoLast() }
}

onMounted(async () => {
  document.addEventListener('fullscreenchange', onFull)
  document.addEventListener('keydown', onKey)
  tick = setInterval(() => {
    if (speakers.value.some((x) => x.running_since) || motions.value.some((x) => x.running_since)) now.value = Date.now()
  }, 100)
  offLocal = onLocal(applyLocal)
  if (serverless) {
    if (isLocal) loadLocal()
    loading.value = false
    return
  }
  const [c, d] = await Promise.all([
    supabase.from('cmd_committees').select('name').eq('id', committeeId).single(),
    supabase.from('cmd_delegates').select('id, display_name, country, source').eq('committee_id', committeeId).order('country'),
    loadSession(),
  ])
  committeeName.value = c.data?.name ?? ''
  allDelegates.value = d.data ?? []
  delegates.value = uniqueDelegates(d.data ?? [])
  preloadFlags(delegates.value.map((x) => x.country))
  loading.value = false
})
// A committee without an account: it lives only in this tab.
function openPractice(setup: { name: string; topic: string; seats: string[] }) {
  resetState()
  committeeName.value = setup.name
  allDelegates.value = delegates.value = setup.seats.map((country, i) => ({ id: `demo-${i}`, country, display_name: '' }))
  preloadFlags(setup.seats)
  session.value = { id: 'demo', title: setup.name, agenda: setup.topic || null, speaker_seconds: 90, status: 'open', official: true }
  agendaDraft.value = setup.topic
}
onBeforeUnmount(() => {
  if (serverless) offlineOnly.holders--
  document.removeEventListener('fullscreenchange', onFull)
  document.removeEventListener('keydown', onKey)
  clearInterval(tick)
  clearTimeout(reloadTimer)
  offLocal?.()
  clearUndo()
  if (channel) supabase.removeChannel(channel)
})

async function start() {
  if (isLocal) return startLocal()
  const { data, error: e } = await supabase.from('cmd_sessions')
    .insert({ committee_id: committeeId, title: committeeName.value })
    .select('*').single()
  if (e) { error.value = t('session.needOnline'); return }
  error.value = ''
  endedElsewhere.value = false
  loading.value = true
  resetState()
  session.value = data
  secondsDraft.value = data.speaker_seconds
  await carryAttendance(data.id)
  await refreshAll()
  subscribe()
  loading.value = false
}

function setStatus(d: Delegate, status: Status) {
  const prev = attendance.value[d.id]
  const key = { session_id: session.value!.id, delegate_id: d.id }
  db.upsert('cmd_attendance', { ...key, status, updated_at: new Date().toISOString() }, 'session_id,delegate_id')
  pushUndo(t('undo.rollCall', { c: d.country }), () =>
    prev ? db.upsert('cmd_attendance', { ...key, status: prev, updated_at: new Date().toISOString() }, 'session_id,delegate_id') : db.remove('cmd_attendance', { delegate_id: d.id, session_id: key.session_id }),
  )
}
function markAll(status: Status) {
  const sid = session.value!.id
  const before = { ...attendance.value }
  db.upsert('cmd_attendance', delegates.value.map((d) => ({ session_id: sid, delegate_id: d.id, status })), 'session_id,delegate_id')
  pushUndo(t('undo.rollCallAll'), () => {
    for (const d of delegates.value) {
      if (before[d.id]) db.upsert('cmd_attendance', { session_id: sid, delegate_id: d.id, status: before[d.id] }, 'session_id,delegate_id')
      else db.remove('cmd_attendance', { delegate_id: d.id, session_id: sid })
    }
  })
}

async function closeCommittee() {
  if (await endSession(t('session.closeConfirm'), t('session.closeCommittee'))) confetti()
}
async function endSession(title = t('session.endConfirm'), yes = t('session.end')) {
  if (!(await ask({ title, yes, danger: true })) || !session.value) return false
  const sid = session.value!.id
  db.update('cmd_sessions', { status: 'closed', ended_at: new Date().toISOString() }, { id: sid })
  leaveSession(false)
  return true
}
function leaveSession(elsewhere = true) {
  if (channel) { supabase.removeChannel(channel); channel = null }
  keepHistory()
  session.value = null
  resetState()
  clearUndo()
  endedElsewhere.value = elsewhere
}
function resetState() {
  attendance.value = {}
  speakers.value = []
  motions.value = []
  votes.value = []
  ballots.value = []
  rollDone.value = false
  openingDone.value = false
  spokenBefore.value = []
  gslReady.value = false
  panel.value = ''
  tab.value = 'gsl'
}

// Tells the management view whether organisers may walk in.
const official = computed(() => session.value?.official !== false)
// Unofficial: the floor is locked, so no clock may keep running on it.
watch(official, (on) => { if (!on) pauseTimers() })
function toggleOfficial() {
  const sid = session.value!.id
  const before = official.value
  db.update('cmd_sessions', { official: !before }, { id: sid })
  pushUndo(t('undo.officialMode'), () => db.update('cmd_sessions', { official: before }, { id: sid }))
}
function saveAgenda() {
  const prev = session.value!.agenda
  const next = agendaDraft.value.trim() || null
  db.update('cmd_sessions', { agenda: next }, { id: session.value!.id })
  pushUndo(t('undo.agenda'), () => db.update('cmd_sessions', { agenda: prev }, { id: session.value!.id }))
  panel.value = ''
}
const clampSeconds = (n: number) => Math.min(3600, Math.max(5, Math.round(Number(n)) || 90))
function bump(delta: number) {
  secondsDraft.value = clampSeconds((Number(secondsDraft.value) || 0) + delta)
}
// Opening the popover starts from the saved value and focuses the field.
watch(settingsOpen, async (open) => {
  if (!open) return
  secondsDraft.value = speakSeconds.value
  applyCurrent.value = true
  await nextTick()
  secInput.value?.select()
})
function saveSeconds() {
  const sid = session.value!.id
  const prev = session.value!.speaker_seconds
  const s = clampSeconds(secondsDraft.value)
  db.update('cmd_sessions', { speaker_seconds: s }, { id: sid })
  let undoCurrent = () => {}
  const c = current.value
  if (applyCurrent.value && c) {
    const before = c.duration_seconds
    db.update('cmd_speakers', { duration_seconds: s }, { id: c.id })
    undoCurrent = () => db.update('cmd_speakers', { duration_seconds: before }, { id: c.id })
  }
  pushUndo(t('undo.speakingTime'), () => { db.update('cmd_sessions', { speaker_seconds: prev }, { id: sid }); undoCurrent() })
  settingsOpen.value = false
}

function addSpeaker(d: Delegate) {
  ops.addSpeaker(session.value!.id, d.id, speakSeconds.value, speakers.value, t('undo.addSpeaker', { c: d.country }))
}
function nextSpeaker() {
  const s = current.value
  if (!s) return
  ops.finish(s, t('undo.nextSpeaker', { c: country(s.delegate_id) }))
}
const previous = computed(() => ops.lastFinished(speakers.value, 'gsl'))
function previousSpeaker() {
  const s = previous.value
  if (!s) return
  pushUndo(t('undo.previousSpeaker', { c: country(s.delegate_id) }), ops.reopen(s, queue.value))
  panel.value = ''
}
function yieldChair() {
  if (!current.value) return
  ops.yieldToChair(current.value, t('undo.yield'))
  panel.value = ''
}
function yieldQuestions() {
  if (!current.value) return
  ops.yieldToQuestions(current.value, t('undo.yield'))
  panel.value = ''
}
function yieldDelegate(d: Delegate) {
  const s = current.value
  if (!s) return
  ops.yieldToDelegate(s, d.id, remainingNum.value, queue.value, t('undo.yield'))
  panel.value = ''
}

const tabs = ['gsl', 'motions', 'mod', 'unmod', 'single', 'vote'] as const
type Tab = (typeof tabs)[number]
const goto = (x: string) => { if ((tabs as readonly string[]).includes(x)) tab.value = x as Tab }
</script>

<template>
  <section class="console">
    <div class="strip">
      <RouterLink :to="isDemo ? { name: 'login' } : isLocal ? { name: 'committees' } : { name: 'roster', params: { id: committeeId } }" class="back" :aria-label="t('nav.back')"><ArrowLeft :size="20" /></RouterLink>
      <img src="/logo.png" alt="" width="26" height="26" />
      <strong class="cname">{{ committeeName }}</strong>
      <span class="grow" />
      <span v-if="isDemo" class="net" role="status">{{ t('demo.badge') }}</span>
      <span v-else-if="isLocal" class="net syncing" :title="t('local.help')" role="status">{{ t('local.badge') }}</span>
      <span v-else class="net" :class="netState" role="status">
        <i aria-hidden="true" />
        {{ t('net.' + netState, { n: pending.length }) }}
      </span>
      <button class="lang" :disabled="!canUndo" :title="canUndo ? lastLabel : ''" @click="undoLast"><Undo2 :size="16" /> {{ t('session.undo') }}<template v-if="canUndo"> · {{ lastLabel }}</template></button>
      <button class="lang" :aria-pressed="soundOn" :aria-label="t('session.sound')" :title="t('session.sound')" @click="toggleSound"><Bell v-if="soundOn" :size="16" /><BellOff v-else :size="16" /></button>
      <button class="lang" :aria-pressed="full" @click="toggleFull">{{ full ? t('session.exitFull') : t('session.fullscreen') }}</button>
      <ThemeToggle />
    </div>
    <p v-if="!serverless && netState === 'offline'" class="offline" role="alert">{{ t('net.offlineHelp') }}</p>
    <p v-if="!serverless && rejected.length" class="err" role="alert">
      {{ t('net.rejected', { n: rejected.length }) }}
      <button class="lang" @click="dismissRejected">{{ t('net.dismiss') }}</button>
    </p>
    <LoadingScreen v-if="loading" :cards="12" />
    <p v-if="error" class="err" role="alert">{{ error }}</p>

    <PracticeSetup v-if="isDemo && !loading && !session" @start="openPractice" />
    <div v-else-if="!loading && !session" class="card start">
      <h1>{{ committeeName }}</h1>
      <p v-if="endedElsewhere" role="status">{{ t('session.endedElsewhere') }}</p>
      <p class="muted">{{ t('session.noSession') }}</p>
      <p v-if="isLocal" class="muted">{{ t('local.help') }}</p>
      <button class="btn" @click="start">{{ t('session.start') }}</button>
    </div>

    <template v-if="session && !loading">
      <!-- Folded by default so the speaker screen fits without scrolling. -->
      <div ref="headEl" class="hd" @mouseenter="noHover || openHead()" @mouseleave="noHover || closeHead()" @focusin="noHover || openHead()" @focusout="noHover || onHeadBlur($event)">
      <header class="mini-head card" tabindex="0" :aria-expanded="headOpen" @click="noHover && headOpen ? closeHead(0) : openHead()">
        <span class="label">{{ t('session.agenda') }}</span>
        <strong>{{ session.agenda || stageName }}</strong>
        <span class="mh-counts" :aria-label="t('session.attendance')">
          <span class="p" :title="t('session.present')">{{ counts.present }}</span>
          <span class="v" :title="t('session.voting')">{{ counts.voting }}</span>
          <span class="a" :title="t('session.absent')">{{ counts.absent }}</span>
        </span>
        <button class="mode" :class="{ off: !official }" :title="t('session.modeToggle')" @click.stop="toggleOfficial">{{ t(official ? 'session.official' : 'session.unofficial') }}</button>
        <button v-if="phase === 'main' && !openingDone && panel !== 'opening' && panel !== 'choose'" class="btn mh-opening" @click.stop="panel = 'opening'">{{ t('opening.take') }}</button>
        <ChevronDown :size="18" class="hd-arrow" :class="{ open: headOpen }" aria-hidden="true" />
      </header>
      <Transition name="hd">
      <header v-if="headOpen" class="top card" @click="($event.target as HTMLElement).closest('button') && closeHead(0)">
        <div class="agenda">
          <span class="label">{{ t('session.agenda') }}</span>
          <strong>{{ session.agenda || stageName }}</strong>
        </div>
        <div class="side">
        <div class="counts" :aria-label="t('session.attendance')">
          <span class="count p"><b>{{ counts.present }}</b>{{ t('session.present') }}</span>
          <span class="count v"><b>{{ counts.voting }}</b>{{ t('session.voting') }}</span>
          <span class="count a"><b>{{ counts.absent }}</b>{{ t('session.absent') }}</span>
        </div>
        <div class="actions">
          <button class="mode" :class="{ off: !official }" :title="t('session.modeToggle')" @click="toggleOfficial">{{ t(official ? 'session.official' : 'session.unofficial') }}</button>
          <button class="lang" @click="panel = panel === 'agenda' ? '' : 'agenda'">{{ t('session.setAgenda') }}</button>
          <button v-if="phase !== 'roll'" class="btn small" @click="panel = panel === 'roll' ? '' : 'roll'">{{ t('session.rollCall') }}</button>
          <button class="lang end" @click="endSession()">{{ t('session.end') }}</button>
          <button class="lang end" @click="closeCommittee">{{ t('session.closeCommittee') }}</button>
        </div>
        </div>
      </header>
      </Transition>
      </div>

      <div v-if="panel === 'agenda'" class="card pad">
        <form class="inline" @submit.prevent="saveAgenda">
          <input v-model="agendaDraft" :placeholder="t('session.agendaPlaceholder')" />
          <button class="btn small">{{ t('session.save') }}</button>
        </form>
      </div>

      <RollCall
        v-if="phase === 'roll' || panel === 'roll'" :delegates="delegates" :attendance="attendance"
        :done-label="t(phase === 'roll' ? 'roll.done' : 'roll.back')"
        @status="setStatus" @all="markAll('present')" @done="finishRoll"
      />
      <div v-else-if="panel === 'choose' && !openingDone" class="card ch rise">
        <h1>{{ t('opening.next') }}</h1>
        <div class="ch-acts">
          <button class="btn" @click="panel = 'opening'">{{ t('opening.take') }}</button>
          <button class="lang" @click="panel = ''">{{ t('opening.toGsl') }}</button>
        </div>
      </div>
      <OpeningSpeech
        v-else-if="panel === 'opening'" :class="{ locked: !official }" :inert="!official" :session-id="session.id" :delegates="delegates" :attendance="attendance"
        :speakers="speakers" :spoken-before="spokenBefore" :now="now" @finish="finishOpening" @back="panel = ''"
      />
      <div v-else :class="{ locked: !official }" :inert="!official">
      <div v-if="tab === 'gsl' && gslSetup" class="gs rise">
        <div class="gs-head">
          <h2>{{ t('session.addSpeakers') }}</h2>
          <div class="gs-acts">
            <button class="lang gs-clear" :disabled="!queue.length" @click="clearGsl"><Trash2 :size="16" />{{ t('session.clear') }}</button>
            <button class="btn gs-go" :disabled="!queue.length" @click="gslReady = true">{{ t('session.startSpeeches') }}<ArrowRight :size="18" /></button>
          </div>
        </div>
        <SpeakerAdd
          :delegates="presentDelegates" :by-id="byId" :queue="queue" @add="addSpeaker"
          @move="(s, dir) => ops.moveSpeaker(queue, s, dir, t('undo.moveSpeaker'))"
          @remove="(s) => ops.removeSpeaker(s, t('undo.removeSpeaker', { c: country(s.delegate_id) }))"
        />
      </div>

      <div v-else-if="tab === 'gsl'" class="rise">
        <SpeakerStage
          can-settings can-yield v-model:settings-open="settingsOpen"
          :current="current ? country(current.delegate_id) : null"
          :clock="fmt(remainingNum)" :total="totalFmt" :total-ms="(current?.duration_seconds ?? speakSeconds) * 1000" :remaining-ms="remainingNum" :running="!!current?.running_since"
          :next="upcoming.map((s) => country(s.delegate_id))"
          :yielded-to="current?.yielded_to" :yielded-from="current?.yielded_from ? country(current.yielded_from) : null"
          @play="current && ops.toggleTimer(current)" @reset="current && ops.resetTimer(current, t('undo.resetTimer'))"
          @adjust="(sec) => current && ops.adjustTime(current, sec, t('undo.adjustTime'))"
          @done="nextSpeaker" :can-previous="!!previous" @previous="previousSpeaker" @yield="panel = panel === 'yield' ? '' : 'yield'"
        >
          <template #settings="{ close }">
            <form class="sform" @submit.prevent="saveSeconds">
              <h3>{{ t('session.speakingTime') }}</h3>
              <p class="muted small">{{ t('session.speakingTimeHelp') }}</p>
              <div class="stepper">
                <button type="button" :aria-label="t('session.minus5')" @click="bump(-5)"><Minus :size="18" /></button>
                <input ref="secInput" v-model.number="secondsDraft" type="number" min="5" max="3600" inputmode="numeric" :aria-label="t('session.speakingTime')" />
                <button type="button" :aria-label="t('session.plus5')" @click="bump(5)"><Plus :size="18" /></button>
              </div>
              <p class="preview" aria-live="polite">{{ fmt(clampSeconds(secondsDraft) * 1000) }}</p>
              <div class="presets">
                <button v-for="p in presets" :key="p" type="button" :class="{ on: clampSeconds(secondsDraft) === p }" @click="secondsDraft = p">{{ p }}</button>
              </div>
              <label v-if="current" class="chk">
                <input v-model="applyCurrent" type="checkbox" />
                <span>{{ t('session.applyCurrent', { c: country(current.delegate_id) }) }}</span>
              </label>
              <div class="sact">
                <button type="button" class="lang" @click="close">{{ t('modes.cancel') }}</button>
                <button class="btn small">{{ t('session.save') }}</button>
              </div>
            </form>
          </template>
        </SpeakerStage>

        <div v-if="panel === 'yield' && current" class="yl-back" @click.self="panel = ''">
          <div class="yl-box" role="dialog" aria-modal="true" aria-labelledby="yl-title">
            <div class="yl-head">
              <h3 id="yl-title">{{ t('session.yieldTitle', { c: country(current.delegate_id) }) }}</h3>
              <button ref="ylClose" class="yl-close" :aria-label="t('modes.cancel')" :title="t('modes.cancel') + ' (Esc)'" @click="panel = ''"><X :size="20" /></button>
            </div>
            <div class="yl-opts">
              <button class="lang" @click="yieldChair">{{ t('session.yieldChair') }}</button>
              <button class="lang" @click="yieldQuestions">{{ t('session.yieldToQuestions') }}</button>
            </div>
            <p class="muted small">{{ t('session.yieldDelegate') }}</p>
            <ul class="pick pgrid">
              <li v-for="d in yieldTargets" :key="d.id"><button @click="yieldDelegate(d)"><span><CountryFlag :name="d.country" />{{ d.country }}</span><ArrowRight :size="16" /></button></li>
            </ul>
          </div>
        </div>

        <div class="manage gs-acts"><button class="lang gs-clear" :disabled="!queue.length" @click="clearGsl"><Trash2 :size="16" />{{ t('session.clear') }}</button><button class="lang" :aria-expanded="manage" @click="manage = !manage">{{ manage ? t('session.hideManage') : t('session.manage') }}</button></div>
        <SpeakerAdd
          v-if="manage" class="rise" :delegates="presentDelegates" :by-id="byId" :queue="upcoming" :first-number="2" @add="addSpeaker"
          @move="(s, dir) => ops.moveSpeaker(queue, s, dir, t('undo.moveSpeaker'))"
          @remove="(s) => ops.removeSpeaker(s, t('undo.removeSpeaker', { c: country(s.delegate_id) }))"
        />
      </div>

      <div v-if="tab !== 'gsl'" :key="tab" class="modes rise">
        <MotionsTab
          v-if="tab === 'motions'" :session-id="session.id" :motions="motions" :delegates="delegates" :attendance="attendance"
          :default-seconds="session.speaker_seconds" @goto="goto"
        />
        <CaucusPanel
          v-else-if="tab === 'mod' || tab === 'unmod' || tab === 'single'" :key="tab" :kind="tab" :official="official" :session-id="session.id" :motions="motions"
          :delegates="delegates" :attendance="attendance" :speakers="speakers" :now="now" :default-seconds="session.speaker_seconds"
         
        />
        <VoteTab
          v-else-if="tab === 'vote'" :session-id="session.id" :votes="votes" :ballots="ballots" :motions="motions"
          :delegates="delegates" :attendance="attendance"
        />
      </div>

      <nav ref="menuEl" class="tabbar" :class="{ away: !menuShown }" :aria-label="t('session.modes')" @focusin="showMenu">
        <button v-for="m in tabs" :key="m" :class="{ on: m === tab }" :aria-current="m === tab" @click="tab = m">
          {{ t('session.tabs.' + m) }}
          <i v-if="m !== 'gsl' && m !== 'motions' && m !== 'vote' && motions.some((x) => x.kind === m && x.status === 'active')" class="dot" />
          <i v-else-if="m === 'vote' && votes.some((x) => x.status === 'open')" class="dot" />
          <i v-else-if="m === 'motions' && motions.some((x) => x.status === 'pending')" class="dot warn" />
        </button>
      </nav>
      <!-- Small handle that says the menu is there; a dot if a tab needs attention. -->
      <button class="tb-handle" :class="{ away: menuShown }" tabindex="-1" :aria-label="t('session.showMenu')" @click="showMenu">
        <i v-if="attention" class="dot warn" />
      </button>
      </div>
    </template>
  </section>
</template>

<style scoped>
.locked { opacity: 0.45 }
.console { padding-bottom: 112px }
.strip { display: flex; align-items: center; gap: 10px; padding: 10px 0 }
.strip .back { text-decoration: none; font-size: 22px; line-height: 1; padding: 4px 10px; border-radius: 6px; color: var(--text-muted) }
.strip .back:hover { background: var(--cream-deep) }
.strip .grow { flex: 1 }
.net { display: inline-flex; align-items: center; gap: 6px; white-space: nowrap; font-size: 13px; font-weight: 700; padding: 5px 10px; border-radius: 999px; background: var(--success-soft); color: var(--success-text) }
.net i { width: 8px; height: 8px; border-radius: 50%; background: #3e7c4f }
.net.offline { background: var(--danger-soft); color: var(--danger) }
.net.offline i { background: var(--danger) }
.net.reconnecting, .net.syncing { background: var(--warn-soft); color: var(--warn-text) }
.net.reconnecting i, .net.syncing i { background: #d99a2b; animation: blink 1s infinite }
@keyframes blink { 50% { opacity: .3 } }
.offline { background: var(--danger-soft); border: 1px solid var(--danger-line); color: var(--danger); border-radius: 6px; padding: 8px 14px; margin: 0 0 10px; font-weight: 600 }
.sform { display: grid; gap: 12px; max-width: none }
.sform h3 { margin: 0; font-size: 1.05rem }
.sform .small { margin: -6px 0 0 }
.stepper { display: grid; grid-template-columns: 44px 1fr 44px; gap: 8px }
.stepper button { height: 44px; border-radius: 8px; border: 1px solid var(--divider); background: var(--white); font-size: 20px; cursor: pointer }
.stepper button:hover { background: var(--cream-deep) }
.stepper input { text-align: center; font-size: 1.4rem; font-weight: 700; font-family: var(--font-display); min-width: 0 }
.preview { margin: -2px 0 0; text-align: center; color: var(--text-muted); font-variant-numeric: tabular-nums; font-weight: 600 }
.presets { display: flex; gap: 6px }
.presets button { flex: 1; height: 36px; border-radius: 6px; border: 1px solid var(--divider); background: var(--white); font: inherit; font-weight: 700; cursor: pointer }
.presets button.on { background: var(--accent); color: #fff; border-color: var(--accent) }
.chk { display: flex; align-items: flex-start; gap: 10px; font-weight: 500; font-size: 14px; cursor: pointer }
.chk input { min-height: 0; width: 18px; height: 18px; margin-top: 1px; accent-color: var(--accent) }
.sact { display: flex; justify-content: flex-end; gap: 8px }
.small { font-size: 13px }
.lang:disabled { opacity: .45; cursor: default }
.cname { font-family: var(--font-display); font-size: 1.15rem }
.start { text-align: center; padding: 48px 20px; margin-top: 24px }
.pad { padding: 20px }
.top { display: flex; gap: 18px; align-items: flex-start; flex-wrap: wrap; margin-top: 14px }
.agenda { flex: 1 1 320px; min-width: 0; display: grid; gap: 2px }
.side { display: grid; gap: 10px; justify-items: end; margin-left: auto }
.side .actions { flex-wrap: wrap; justify-content: flex-end }
.agenda strong { font-family: var(--font-display); font-size: clamp(1.6rem, 3.6vw, 2.8rem); line-height: 1.1 }
.manage { display: flex; justify-content: flex-end; margin: 12px 0 }
.pgrid { grid-template-columns: repeat(auto-fill, minmax(180px, 1fr)); max-height: 40vh }
.label { font-size: 12px; text-transform: uppercase; letter-spacing: .05em; color: var(--text-tertiary); font-weight: 700 }
.counts { display: flex; gap: 8px }
.count { display: grid; place-items: center; min-width: 72px; padding: 6px 10px; border-radius: 8px; font-size: 12px; font-weight: 600 }
.count b { font-size: 22px; font-family: var(--font-display) }
.count.p { background: var(--success-soft); color: var(--success-text) }
.count.v { background: var(--info-soft); color: var(--info) }
.count.a { background: var(--danger-soft); color: var(--danger) }
.actions { display: flex; gap: 8px; align-items: center }
.inline { display: flex; gap: 10px; max-width: none }
.inline input { flex: 1 }
.row { display: flex; align-items: center; gap: 10px }
.grid { display: grid; grid-template-columns: 1.4fr 1fr; gap: 18px; margin-top: 18px; align-items: start }
.clock { font-family: var(--font-display); font-size: clamp(3rem, 9vw, 5.5rem); font-weight: 700; text-align: center; font-variant-numeric: tabular-nums; padding: 18px 0 }
.clock span { color: var(--text-tertiary) }
.timer.up .clock { color: var(--danger) }
.ctrl { display: flex; justify-content: center; gap: 10px }
.ctrl button { width: 56px; height: 44px; border-radius: 8px; border: 1px solid var(--divider); background: var(--white); font-size: 18px; cursor: pointer }
.ctrl .go { background: var(--accent); color: #fff; border-color: var(--accent); width: 96px }
.ctrl button:disabled { opacity: .4; cursor: default }
.timer h3 { margin: 24px 0 8px; font-size: 1.05rem }
.cur { display: flex; justify-content: space-between; align-items: center; padding: 12px 14px; background: var(--accent-soft); border-radius: 8px; font-size: 1.2rem }
.up-list { margin: 0; padding-left: 22px; display: grid; gap: 6px }
.up-list li { padding-right: 4px }
.x { float: right; border: 0; background: none; cursor: pointer; color: var(--text-tertiary); font-size: 18px }
.pick { list-style: none; padding: 0; margin: 0; display: grid; gap: 6px; max-height: 52vh; overflow: auto }
.pick button { width: 100%; display: flex; justify-content: space-between; border: 1px solid var(--divider); background: var(--white); border-radius: 6px; padding: 10px 14px; font: inherit; font-weight: 600; cursor: pointer }
.pick button:hover { border-color: var(--accent); background: var(--accent-soft) }
.tabbar { position: fixed; z-index: 20; left: 0; right: 0; bottom: calc(22px + env(safe-area-inset-bottom)); width: fit-content; max-width: calc(100% - 24px); margin: 0 auto; display: flex; gap: 4px; padding: 6px; overflow-x: auto; scrollbar-width: none; background: var(--surface-glass); border: 1px solid var(--divider); border-radius: 10px; box-shadow: var(--shadow-md) }
.tabbar button { position: relative; flex: none; border: 0; background: none; padding: 11px 20px; border-radius: 999px; font: inherit; font-weight: 700; color: var(--text-tertiary); cursor: pointer; transition: background var(--dur-fast) ease, color var(--dur-fast) ease }
.tabbar button:hover { background: var(--cream-deep); color: var(--text) }
.tabbar button.on { background: var(--accent); color: #fff }
.dot { position: absolute; top: 5px; right: 8px; width: 8px; height: 8px; border-radius: 50%; background: #3e7c4f; box-shadow: 0 0 0 2px var(--white) }
.dot.warn { background: #d99a2b }
.tabbar { transition: opacity .2s ease, translate .25s var(--ease-out) }
.tabbar.away { opacity: 0; translate: 0 calc(100% + 30px); pointer-events: none }
.tb-handle { position: fixed; z-index: 19; left: 0; right: 0; bottom: 8px; width: 120px; height: 8px; margin: 0 auto; padding: 0; border: 0; border-radius: 999px; background: var(--text-tertiary); opacity: .5; cursor: pointer; transition: opacity .2s ease }
.tb-handle.away { opacity: 0; pointer-events: none }
.tb-handle .dot { top: -2px; right: -14px }
.yl-back { position: fixed; inset: 0; z-index: 40; display: grid; place-items: center; padding: 16px; background: rgb(0 0 0 / .5); backdrop-filter: blur(3px) }
.yl-box { display: flex; flex-direction: column; gap: 12px; width: min(760px, 100%); max-height: calc(100vh - 32px); padding: 22px; border-radius: 10px; background: var(--white); border: 1px solid var(--divider); box-shadow: var(--shadow-lg); animation: rise .2s var(--ease-out) backwards }
.yl-head { display: flex; justify-content: space-between; align-items: center; gap: 12px }
.yl-head h3 { margin: 0; font-size: 1.3rem }
.yl-close { flex: none; display: grid; place-items: center; width: 36px; height: 36px; border: 0; border-radius: 999px; background: var(--cream-deep); color: var(--text); cursor: pointer }
.yl-opts { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 8px }
.yl-opts button { justify-content: center; min-height: 52px; border-radius: 999px }
.yl-box p { margin: 4px 0 0 }
.yl-box .pick { min-height: 0; overflow: auto }
.gs { margin-top: 18px }
.gs-head { display: flex; justify-content: space-between; align-items: center; gap: 12px; flex-wrap: wrap; margin-bottom: 12px }
.gs-head h2 { margin: 0 }
.gs-go { gap: 8px; border-radius: 999px }
.gs-acts { display: flex; align-items: center; gap: 8px }
.gs-clear:hover:not(:disabled) { background: var(--danger-soft); color: var(--danger); border-color: var(--danger-line) }
.mini-head { display: flex; align-items: center; gap: 12px; margin-top: 4px; padding: 8px 10px 8px 18px }
.mini-head strong { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-family: var(--font-display); font-size: 1.15rem }
.mode { flex: none; border: 0; border-radius: 999px; padding: 6px 14px; font: inherit; font-size: 13px; font-weight: 700; cursor: pointer; background: var(--danger-soft); color: var(--danger) }
.mode.off { background: var(--success-soft); color: var(--success-text) }
.mh-counts { display: flex; gap: 6px }
.mh-counts span { min-width: 34px; padding: 3px 10px; border-radius: 999px; text-align: center; font-weight: 700; font-size: 14px }
.mh-counts .p { background: var(--success-soft); color: var(--success-text) }
.mh-counts .v { background: var(--info-soft); color: var(--info) }
.mh-counts .a { background: var(--danger-soft); color: var(--danger) }
.hd { position: relative; z-index: 30; margin-bottom: 18px }
.mini-head { cursor: default }
.mh-opening { flex: none; min-height: 34px; padding: 0 16px; border-radius: 999px; font-size: 14px; box-shadow: none }
.hd-arrow { flex: none; color: var(--text-tertiary); transition: rotate .2s var(--ease-out) }
.hd-arrow.open { rotate: 180deg }
/* Floats over the page, so nothing below jumps. No gap: the pointer can move into it. */
.hd .top { position: absolute; top: 100%; left: 0; right: 0; margin-top: 0; box-shadow: var(--shadow-lg) }
.hd-enter-active, .hd-leave-active { transition: opacity .16s ease, translate .18s var(--ease-out) }
.hd-enter-from, .hd-leave-to { opacity: 0; translate: 0 -8px }
.ch { display: grid; justify-items: center; gap: 20px; padding: 48px 20px; text-align: center; border-radius: 10px }
.ch h1 { margin: 0 }
.ch-acts { display: flex; gap: 12px; flex-wrap: wrap; justify-content: center }
.ch-acts button { min-width: 200px; min-height: 56px; border-radius: 999px; font-size: 16px; justify-content: center }
.modes { margin-top: 18px }
@media (max-width: 820px) { .grid { grid-template-columns: 1fr } }
</style>
