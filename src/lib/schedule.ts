// The conference programme is Confexon's event_programs: "Day N" and
// "09:00 - 10:30" typed as text, in local wall-clock time. Day 1 is the
// conference date and the days follow each other. No imports, so the sums stay
// easy to check on their own.
export interface ProgramRow { id: number; event_id: string; day_label: string | null; time_slot: string | null; title: string; sort_order: number }
// start and end are minutes after midnight.
export interface Slot { row: ProgramRow; day: number; start: number; end: number }

const SLOT = /^\s*(\d{1,2})[:.](\d{2})\s*[-–—]\s*(\d{1,2})[:.](\d{2})\s*$/
const DAY = /^\s*(?:day|gün)\s*(\d+)/i

// Rows typed some other way are left out.
export function slots(rows: ProgramRow[]): Slot[] {
  const labels = [...new Set(rows.map((r) => r.day_label ?? ''))]
  return rows.flatMap((row) => {
    const m = SLOT.exec(row.time_slot ?? '')
    if (!m) return []
    const label = row.day_label ?? ''
    const day = Number(DAY.exec(label)?.[1]) || labels.indexOf(label) + 1
    return [{ row, day, start: Number(m[1]) * 60 + Number(m[2]), end: Number(m[3]) * 60 + Number(m[4]) }]
  })
}

// Which conference day `now` falls on; 1 is the conference date.
export function conferenceDay(date: string, now: Date) {
  const [y, m, d] = date.slice(0, 10).split('-').map(Number)
  return Math.round((Date.UTC(now.getFullYear(), now.getMonth(), now.getDate()) - Date.UTC(y!, m! - 1, d!)) / 86_400_000) + 1
}

export const minutesOf = (now: Date) => now.getHours() * 60 + now.getMinutes() + now.getSeconds() / 60

export const clock = (min: number) => `${String(Math.floor(min / 60)).padStart(2, '0')}:${String(min % 60).padStart(2, '0')}`

// The entry running now, the one after it and the whole minutes left.
export function onNow(all: Slot[], day: number, minute: number) {
  const today = all.filter((s) => s.day === day).sort((a, b) => a.start - b.start)
  const slot = today.find((s) => s.start <= minute && minute < s.end)
  if (!slot) return null
  return { slot, next: today.find((s) => s !== slot && s.start >= slot.end) ?? null, left: Math.ceil(slot.end - minute) }
}

// The first entry still to start, later today or on a later day.
export function upcoming(all: Slot[], day: number, minute: number) {
  return all.filter((s) => s.day > day || (s.day === day && s.start > minute)).sort((a, b) => a.day - b.day || a.start - b.start)[0] ?? null
}

// The calendar date of a conference day.
export function dateOfDay(date: string, day: number) {
  const [y, m, d] = date.slice(0, 10).split('-').map(Number)
  return new Date(y!, m! - 1, d! + day - 1)
}

// Running late: the current entry ends later and everything after it moves.
// Returns only the rows that change.
export function delayed(all: Slot[], day: number, minute: number, by: number): ProgramRow[] {
  const cap = (n: number) => Math.min(23 * 60 + 59, n)
  return all.filter((s) => s.day === day && s.end > minute).map((s) => {
    const start = s.start > minute ? cap(s.start + by) : s.start
    return { ...s.row, time_slot: `${clock(start)} - ${clock(cap(s.end + by))}` }
  })
}
