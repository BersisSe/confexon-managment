// Committees the user made themselves (not from Confexon). They are kept in this
// browser only: nothing about them is ever sent to Supabase.
import type { SeatFlags } from './committeeSchema'
import type { Ballot, Delegate, Motion, Speaker, Status, Vote } from './types'

export interface LocalSession {
  id: string; title: string; agenda: string | null; speaker_seconds: number; status: string; official?: boolean
}
export interface LocalCommittee {
  id: string
  owner: string
  name: string
  topic: string
  delegates: Delegate[]
  flags?: SeatFlags
  session: LocalSession | null
  attendance: Record<string, Status>
  speakers: Speaker[]
  motions: Motion[]
  votes: Vote[]
  ballots: Ballot[]
  // Delegates who gave an opening speech in an earlier session.
  spoken: string[]
}

const KEY = 'cmd-local-committees-v1'

function all(): LocalCommittee[] {
  try {
    const list = JSON.parse(localStorage.getItem(KEY) ?? '[]')
    return Array.isArray(list) ? list : []
  } catch { return [] }
}
// False when the browser refused to store it.
function write(list: LocalCommittee[]) {
  try {
    localStorage.setItem(KEY, JSON.stringify(list))
    return true
  } catch { return false }
}

export const listLocal = (owner: string) => all().filter((c) => c.owner === owner)
export const getLocal = (id: string, owner: string) => listLocal(owner).find((c) => c.id === id) ?? null

export function createLocal(owner: string, setup: { name: string; topic: string; seats: string[]; flags?: SeatFlags }) {
  const id = crypto.randomUUID()
  const committee: LocalCommittee = {
    id, owner, name: setup.name, topic: setup.topic, flags: setup.flags,
    delegates: setup.seats.map((country) => ({ id: crypto.randomUUID(), country, display_name: '' })),
    session: null, attendance: {}, speakers: [], motions: [], votes: [], ballots: [], spoken: [],
  }
  return write([...all(), committee]) ? committee : null
}

export function saveLocal(committee: LocalCommittee) {
  const list = all()
  // Deleted in another tab: do not bring it back.
  if (!list.some((c) => c.id === committee.id)) return false
  return write(list.map((c) => (c.id === committee.id ? committee : c)))
}

export function removeLocal(id: string) {
  write(all().filter((c) => c.id !== id))
  try { localStorage.removeItem(`cmd-opening_done-${id}`) } catch { /* storage unavailable */ }
}
