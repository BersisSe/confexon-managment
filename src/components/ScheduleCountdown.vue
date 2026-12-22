<script setup lang="ts">
// What the programme says is on now and how long is left; event admins can also
// push the rest of the day back.
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { supabase } from '@/lib/supabase'
import { ask } from '@/lib/confirm'
import * as schedule from '@/lib/schedule'

const props = defineProps<{ eventId: string; canDelay?: boolean }>()
const { t, locale } = useI18n()

interface Programme { date: string; rows: schedule.ProgramRow[] }
// The last copy is kept on the device for weak wifi.
const KEY = `cmd-programme-${props.eventId}`
function cached(): Programme | null {
  try { return JSON.parse(localStorage.getItem(KEY) ?? 'null') } catch { return null }
}
const programme = ref<Programme | null>(cached())
const now = ref(new Date())

async function load() {
  const [e, p] = await Promise.all([
    supabase.from('events').select('event_date').eq('id', props.eventId).single(),
    supabase.from('event_programs').select('id, event_id, day_label, time_slot, title, sort_order').eq('event_id', props.eventId).order('sort_order'),
  ])
  if (e.error || p.error) return null
  programme.value = { date: e.data.event_date, rows: p.data }
  try { localStorage.setItem(KEY, JSON.stringify(programme.value)) } catch { /* storage unavailable */ }
  return programme.value
}

// Rereading every minute picks up edits made in Confexon.
let poll: ReturnType<typeof setInterval>
let tick: ReturnType<typeof setInterval>
onMounted(() => {
  load()
  poll = setInterval(load, 60_000)
  tick = setInterval(() => (now.value = new Date()), 5000)
})
onBeforeUnmount(() => {
  clearInterval(poll)
  clearInterval(tick)
})

// The programme's slots and where `at` falls among them.
function read(p: Programme, at: Date) {
  return { all: schedule.slots(p.rows), day: schedule.conferenceDay(p.date, at), minute: schedule.minutesOf(at) }
}
// "Today 08:30", or the date for another day.
function when(date: string, slot: schedule.Slot, today: number) {
  const time = schedule.clock(slot.start)
  if (slot.day === today) return t('schedule.today', { time })
  return `${schedule.dateOfDay(date, slot.day).toLocaleDateString(locale.value, { day: 'numeric', month: 'short' })} · ${time}`
}
const view = computed(() => {
  const p = programme.value
  if (!p) return null
  const { all, day, minute } = read(p, now.value)
  const on = schedule.onNow(all, day, minute)
  // Nothing before the conference date; on its days, gaps say what comes next.
  const next = on || day < 1 ? null : schedule.upcoming(all, day, minute)
  return {
    on,
    next: next && { title: next.row.title, when: when(p.date, next, day) },
    ahead: all.some((s) => s.day === day && s.end > minute),
  }
})

const busy = ref(false)
const problem = ref<'' | 'failed' | 'changed'>('')
const moved = ref<{ by: number; before: schedule.ProgramRow[]; after: schedule.ProgramRow[] } | null>(null)

// One statement, so the whole day moves or none of it does.
async function write(rows: schedule.ProgramRow[]) {
  const { error } = await supabase.from('event_programs').upsert(rows)
  if (error) problem.value = 'failed'
  await load()
  return !error
}
async function delay(by: number) {
  if (!(await ask({ title: t('schedule.confirm', { n: by }), text: t('schedule.confirmHelp'), yes: t('schedule.move', { n: by }) }))) return
  busy.value = true
  problem.value = ''
  const fresh = await load()
  if (!fresh) problem.value = 'failed'
  else {
    const { all, day, minute } = read(fresh, new Date())
    const after = schedule.delayed(all, day, minute, by)
    const before = fresh.rows.filter((r) => after.some((a) => a.id === r.id))
    if (after.length && (await write(after))) moved.value = { by, before, after }
  }
  busy.value = false
}
async function undo() {
  const m = moved.value
  if (!m) return
  busy.value = true
  problem.value = ''
  const fresh = await load()
  // Saving in Confexon replaces the rows; putting old ones back would double them.
  const untouched = m.after.every((a) => fresh?.rows.some((r) => r.id === a.id && r.time_slot === a.time_slot))
  if (!fresh) problem.value = 'failed'
  else if (!untouched) { problem.value = 'changed'; moved.value = null }
  else if (await write(m.before)) moved.value = null
  busy.value = false
}
</script>

<template>
  <div v-if="view?.on || view?.next || (canDelay && (moved || problem))" class="sc-wrap">
    <div v-if="view?.on" class="sc" :class="{ soon: view.on.left <= 5 }">
      <small>{{ view.on.slot.row.title }} · {{ t('schedule.ends', { time: schedule.clock(view.on.slot.end) }) }}</small>
      <span>
        <strong>{{ t('schedule.left', { n: view.on.left }) }}</strong>
        <small v-if="view.on.next">{{ t('schedule.next', { title: view.on.next.row.title }) }}</small>
      </span>
    </div>
    <div v-else-if="view?.next" class="sc">
      <small>{{ t('schedule.next', { title: view.next.title }) }}</small>
      <span><strong>{{ view.next.when }}</strong></span>
    </div>
    <template v-if="canDelay">
      <div v-if="view?.ahead" class="sc-late" role="group" :aria-label="t('schedule.late')">
        <span>{{ t('schedule.late') }}</span>
        <button v-for="n in [5, 10, 15]" :key="n" type="button" :disabled="busy" @click="delay(n)">+{{ n }}</button>
      </div>
      <span v-if="moved" class="sc-note" role="status">
        {{ t('schedule.moved', { n: moved.by }) }}
        <button type="button" class="lang" :disabled="busy" @click="undo">{{ t('session.undo') }}</button>
      </span>
      <span v-if="problem" class="sc-note err" role="alert">{{ t('schedule.' + problem) }}</span>
    </template>
  </div>
</template>

<style scoped>
.sc-wrap { display: flex; flex-wrap: wrap; align-items: center; gap: 12px; min-width: 0 }
.sc { display: grid; padding: 0 10px; min-width: 0 }
.sc small { color: var(--text-tertiary); font-size: 13px; font-weight: 600 }
.sc span { display: flex; align-items: baseline; gap: 10px; flex-wrap: wrap }
.sc strong { font-size: 1.25rem; font-variant-numeric: tabular-nums; white-space: nowrap }
.sc.soon strong { color: var(--warn-text) }
.sc-late { display: flex; align-items: center; gap: 2px; padding: 3px 3px 3px 14px; border: 1px solid var(--divider); border-radius: 999px; font-size: 13px; font-weight: 700; color: var(--text-muted) }
.sc-late span { margin-right: 8px }
.sc-late button { min-width: 44px; min-height: 34px; border: 0; border-radius: 999px; background: var(--cream-deep); color: var(--text); font: inherit; cursor: pointer }
.sc-late button:hover:not(:disabled) { background: var(--accent); color: #fff }
.sc-late button:disabled { opacity: .5; cursor: default }
.sc-note { display: inline-flex; align-items: center; gap: 8px; font-size: 13px; font-weight: 600 }
</style>
