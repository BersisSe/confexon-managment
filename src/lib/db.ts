// Write layer for the chair console, built for flaky conference wifi.
//
// Every write is applied to local state immediately (optimistic), then sent.
// If the network is down the write goes to a persistent outbox and is replayed
// in order once the connection returns, so the chair is never blocked.
// A write is only given up when the server refuses it for good, and even then it
// is kept in a separate list and the chair is told.
import { ref } from 'vue'
import { supabase } from './supabase'

export interface Op {
  opId: string
  table: string
  kind: 'insert' | 'update' | 'delete' | 'upsert'
  payload?: unknown
  match?: Record<string, unknown>
  onConflict?: string
}

const KEY = 'cmd-outbox-v1'
const REJECTED_KEY = 'cmd-rejected-v1'
// Answers that will not change on a retry. Anything else (no network, expired
// login, timeout, rate limit, server error) stays in the outbox.
const PERMANENT = new Set([400, 403, 404, 409, 422])
const UUID_TABLES = new Set(['cmd_speakers', 'cmd_motions', 'cmd_votes', 'cmd_sessions'])

function load(key = KEY): Op[] {
  try { return JSON.parse(localStorage.getItem(key) ?? '[]') } catch { return [] }
}
function save() {
  try { localStorage.setItem(KEY, JSON.stringify(pending.value)) } catch { /* storage unavailable */ }
}

export const pending = ref<Op[]>(load())
export const online = ref(typeof navigator === 'undefined' ? true : navigator.onLine)
export const syncing = ref(false)
export const rejected = ref<Op[]>(load(REJECTED_KEY))

function reject(op: Op, message: string) {
  console.warn('Server rejected a write', op.table, op.kind, message)
  rejected.value = [...rejected.value, op].slice(-100)
  try { localStorage.setItem(REJECTED_KEY, JSON.stringify(rejected.value)) } catch { /* storage unavailable */ }
}
export function dismissRejected() {
  rejected.value = []
  try { localStorage.removeItem(REJECTED_KEY) } catch { /* storage unavailable */ }
}

// Lets readers tell that their snapshot may be older than a write of ours.
export const writes = { count: 0, inFlight: 0 }

// Held by the demo and local-committee consoles: while above zero, changes are
// never sent or queued. A counter, because the next console mounts before the
// previous one unmounts.
export const offlineOnly = { holders: 0 }

type Listener = (op: Op) => void
const listeners = new Set<Listener>()
export function onLocal(fn: Listener) {
  listeners.add(fn)
  return () => listeners.delete(fn)
}
const emitLocal = (op: Op) => listeners.forEach((fn) => fn(op))

async function send(op: Op) {
  const t = supabase.from(op.table)
  let q
  if (op.kind === 'insert') q = t.insert(op.payload as never)
  else if (op.kind === 'upsert') q = t.upsert(op.payload as never, op.onConflict ? { onConflict: op.onConflict } : undefined)
  else {
    q = op.kind === 'update' ? t.update(op.payload as never) : t.delete()
    for (const [k, v] of Object.entries(op.match ?? {})) q = q.eq(k, v as never)
  }
  const { error, status } = await q
  return error ? { message: error.message, status } : null
}

async function exec(op: Op) {
  try {
    // Signed out, an update or delete matches no rows and still reports success.
    const { data } = await supabase.auth.getSession()
    if (!data.session) return { message: 'no session', status: 401 }
    return await send(op)
  } catch (e) {
    return { message: String(e), status: 0 }
  }
}

function enqueue(op: Op) {
  pending.value = [...pending.value, op]
  save()
}

export async function flush() {
  if (syncing.value || !pending.value.length) return
  syncing.value = true
  try {
    while (pending.value.length) {
      const op = pending.value[0]!
      const error = await exec(op)
      if (error && !PERMANENT.has(error.status)) break
      if (error) reject(op, error.message)
      pending.value = pending.value.slice(1)
      save()
    }
  } finally {
    syncing.value = false
  }
}

async function run(op: Omit<Op, 'opId'>) {
  const full: Op = { ...op, opId: crypto.randomUUID() }
  writes.count++
  emitLocal(full)
  if (offlineOnly.holders > 0) return { error: null, queued: false }
  if (pending.value.length || !online.value) {
    enqueue(full)
    return { error: null, queued: true }
  }
  writes.inFlight++
  const error = await exec(full)
  writes.inFlight--
  if (error && !PERMANENT.has(error.status)) {
    enqueue(full)
    return { error: null, queued: true }
  }
  if (error) reject(full, error.message)
  return { error: error ? new Error(error.message) : null, queued: false }
}

export const db = {
  insert<T extends Record<string, unknown>>(table: string, row: T) {
    const full = UUID_TABLES.has(table) && !('id' in row) ? { id: crypto.randomUUID(), ...row } : row
    return { row: full as T & { id: string }, done: run({ table, kind: 'insert', payload: full }) }
  },
  update(table: string, patch: Record<string, unknown>, match: Record<string, unknown>) {
    return run({ table, kind: 'update', payload: patch, match })
  },
  upsert(table: string, row: unknown, onConflict?: string) {
    return run({ table, kind: 'upsert', payload: row, onConflict })
  },
  remove(table: string, match: Record<string, unknown>) {
    return run({ table, kind: 'delete', match })
  },
}

if (typeof window !== 'undefined') {
  window.addEventListener('online', () => { online.value = true; flush() })
  window.addEventListener('offline', () => { online.value = false })
  setInterval(() => { if (pending.value.length && online.value) flush() }, 4000)
}
