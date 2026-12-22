<script setup lang="ts">
// A committee's awards. Drafts open only with the chair's own PIN and lock
// again by themselves; once sent, the names cannot be read here at all.
import { Lock, MonitorOff, Plus, Send, Trash2, Trophy } from 'lucide-vue-next'
import { onBeforeUnmount, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { supabase } from '@/lib/supabase'
import { ask } from '@/lib/confirm'

const props = defineProps<{ committeeId: string; delegates: { id: string; display_name: string; country: string }[] }>()
const { t } = useI18n()

interface Draft { id: string; title: string; delegate_name: string; country: string }
type Status = 'ok' | 'no_pin' | 'need_pin' | 'wrong' | 'locked'
const IDLE_MS = 60_000
const status = ref<Status | ''>('')
const drafts = ref<Draft[]>([])
const sent = ref(0)
const delegate = ref('')
const title = ref('')
const entry = ref('')
const again = ref('')
const busy = ref(false)
const error = ref('')
// Only suggestions: any name can be typed.
const suggestions = ['Best Delegate', 'Outstanding Delegate', 'Honorable Mention', 'Future Promising']
// Kept in memory only, and forgotten on lock.
let pin = ''

let idle: ReturnType<typeof setTimeout>
function touch() {
  clearTimeout(idle)
  if (pin) idle = setTimeout(lock, IDLE_MS)
}
function lock() {
  clearTimeout(idle)
  pin = ''
  drafts.value = []
  delegate.value = title.value = entry.value = again.value = ''
  if (status.value === 'ok') status.value = 'need_pin'
}
const onHidden = () => { if (document.hidden) lock() }

async function load() {
  const { data, error: e } = await supabase.rpc('cmd_award_list', { p_committee: props.committeeId, p_pin: pin || null })
  if (e) { error.value = t('awards.loadFailed'); return }
  status.value = data.status
  sent.value = data.sent
  drafts.value = data.drafts ?? []
  if (pin && data.status !== 'ok') pin = ''
}
async function unlock() {
  error.value = ''
  busy.value = true
  if (status.value === 'no_pin') {
    if (entry.value !== again.value) error.value = t('awards.pinDiffer')
    else {
      const { data, error: e } = await supabase.rpc('cmd_award_pin_set', { p_pin: entry.value })
      if (e || data !== 'ok') error.value = t('awards.failed')
    }
    if (error.value) { busy.value = false; return }
  }
  pin = entry.value
  entry.value = again.value = ''
  await load()
  if (status.value === 'wrong') error.value = t('awards.pinWrong')
  touch()
  busy.value = false
}
// The writing functions answer 'ok' or why the PIN was refused.
async function run(fn: string, args: Record<string, unknown>) {
  busy.value = true
  error.value = ''
  const { data, error: e } = await supabase.rpc(fn, { ...args, p_pin: pin })
  if (e) error.value = t('awards.failed')
  else if (data !== 'ok') lock()
  await load()
  busy.value = false
  return !e && data === 'ok'
}
async function add() {
  if (!delegate.value || !title.value.trim()) return
  if (await run('cmd_award_add', { p_committee: props.committeeId, p_delegate: delegate.value, p_title: title.value })) delegate.value = ''
}
async function submit() {
  if (!(await ask({ title: t('awards.submitConfirm', { n: drafts.value.length }), text: t('awards.submitHelp'), yes: t('awards.submit') }))) return
  await run('cmd_award_submit', { p_committee: props.committeeId })
}
onMounted(() => {
  load()
  document.addEventListener('visibilitychange', onHidden)
})
onBeforeUnmount(() => {
  lock()
  document.removeEventListener('visibilitychange', onHidden)
})
</script>

<template>
  <div class="aw card" @pointerdown="touch" @keydown="touch">
    <p class="aw-warn"><MonitorOff :size="20" aria-hidden="true" />{{ t('awards.noProjector') }}</p>
    <header class="aw-head">
      <h3>{{ t('awards.heading') }}</h3>
      <p class="muted">{{ t('awards.intro') }}</p>
    </header>
    <p v-if="sent" class="aw-sent"><Trophy :size="18" aria-hidden="true" /> {{ t('awards.sent', { n: sent }) }}</p>

    <p v-if="status === 'locked'" class="err" role="alert">{{ t('awards.pinLocked') }}</p>
    <form v-else-if="status === 'need_pin' || status === 'wrong' || status === 'no_pin'" class="aw-pin" @submit.prevent="unlock">
      <Lock :size="24" aria-hidden="true" />
      <p>{{ t(status === 'no_pin' ? 'awards.pinNew' : 'awards.pinAsk') }}</p>
      <input v-model="entry" type="password" inputmode="numeric" autocomplete="off" pattern="[0-9]{4,8}" maxlength="8" :aria-label="t('awards.pin')" :placeholder="t('awards.pin')" required />
      <input v-if="status === 'no_pin'" v-model="again" type="password" inputmode="numeric" autocomplete="off" pattern="[0-9]{4,8}" maxlength="8" :aria-label="t('awards.pinAgain')" :placeholder="t('awards.pinAgain')" required />
      <button class="btn small" :disabled="busy">{{ t(status === 'no_pin' ? 'awards.pinSet' : 'awards.unlock') }}</button>
    </form>

    <template v-else-if="status === 'ok'">
      <form class="aw-form" @submit.prevent="add">
        <label>{{ t('roster.delegate') }}
          <select v-model="delegate" required>
            <option value="" disabled>{{ t('awards.choose') }}</option>
            <option v-for="d in delegates" :key="d.id" :value="d.id">{{ d.country }}, {{ d.display_name }}</option>
          </select>
        </label>
        <label>{{ t('awards.name') }}<input v-model="title" maxlength="80" autocomplete="off" :placeholder="t('awards.namePlaceholder')" required /></label>
        <div class="aw-chips" role="group" :aria-label="t('awards.suggestions')">
          <span>{{ t('awards.suggestions') }}</span>
          <button v-for="s in suggestions" :key="s" type="button" :aria-pressed="title === s" @click="title = s">{{ s }}</button>
        </div>
        <button class="btn aw-add" :disabled="busy || !delegate || !title.trim()"><Plus :size="18" aria-hidden="true" />{{ t('awards.add') }}</button>
      </form>

      <div class="aw-list">
        <h4>{{ t('awards.drafts') }}<span v-if="drafts.length">{{ drafts.length }}</span></h4>
        <ul v-if="drafts.length">
          <li v-for="a in drafts" :key="a.id">
            <Trophy :size="18" aria-hidden="true" />
            <span class="what"><strong>{{ a.title }}</strong><small class="muted">{{ a.country }}, {{ a.delegate_name }}</small></span>
            <button type="button" class="lang" :disabled="busy" :aria-label="t('session.remove')" :title="t('session.remove')" @click="run('cmd_award_remove', { p_id: a.id })"><Trash2 :size="16" /></button>
          </li>
        </ul>
        <p v-else class="aw-empty">{{ t('awards.none') }}</p>
      </div>

      <div class="aw-foot">
        <small class="muted">{{ t('awards.hidden') }}</small>
        <button type="button" class="lang" @click="lock"><Lock :size="16" /> {{ t('awards.lockNow') }}</button>
        <button type="button" class="btn small" :disabled="busy || !drafts.length" @click="submit"><Send :size="16" aria-hidden="true" />{{ t('awards.submit') }}</button>
      </div>
    </template>

    <p v-if="error" class="err" role="alert">{{ error }}</p>
  </div>
</template>

<style scoped>
.aw { display: grid; gap: 14px; margin-bottom: 18px }
.aw-warn { display: flex; align-items: center; gap: 10px; margin: 0; padding: 10px 14px; border: 1px solid var(--warn-line); border-radius: var(--radius); background: var(--warn-soft); color: var(--warn-text); font-weight: 700 }
.aw-warn svg { flex: none }
.aw-sent { display: flex; align-items: center; gap: 8px; margin: 0; font-weight: 700 }
.aw-pin { display: grid; justify-items: center; gap: 10px; max-width: none; text-align: center }
.aw-pin p { margin: 0; max-width: 46ch }
.aw-pin input { width: min(240px, 100%); text-align: center; letter-spacing: .3em }
.aw-head h3 { margin: 0 0 2px; font-size: 1.2rem }
.aw-head p { margin: 0 }
/* min-width 0 keeps a long delegate name from pushing into the next field. */
.aw-form { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 14px; width: 100%; max-width: none }
.aw-form label { min-width: 0 }
.aw-form select, .aw-form input { width: 100%; min-width: 0; min-height: 48px }
.aw-chips { grid-column: 1 / -1; display: flex; flex-wrap: wrap; align-items: center; gap: 8px }
.aw-chips span { margin-right: 4px; color: var(--text-tertiary); font-size: 14px; font-weight: 600 }
.aw-chips button { min-height: 34px; padding: 0 14px; border: 1px solid var(--divider); border-radius: 999px; background: var(--field); color: var(--text); font: inherit; font-size: 14px; font-weight: 600; cursor: pointer }
.aw-chips button:hover { border-color: var(--accent) }
.aw-chips button[aria-pressed='true'] { background: var(--accent); border-color: var(--accent); color: #fff }
.aw-add { grid-column: 1 / -1; justify-self: start; gap: 8px }
.aw-list { display: grid; gap: 8px; padding-top: 14px; border-top: 1px solid var(--divider) }
.aw-list h4 { display: flex; align-items: center; gap: 8px; margin: 0 }
.aw-list h4 span { min-width: 24px; padding: 0 7px; border-radius: 999px; background: var(--accent); color: #fff; text-align: center; font-size: 13px }
.aw-empty { margin: 0; padding: 18px; border: 1px dashed var(--divider); border-radius: var(--radius); color: var(--text-tertiary); text-align: center }
ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 8px }
li { display: flex; align-items: center; gap: 12px; padding: 8px 12px; border: 1px solid var(--divider); border-radius: var(--radius) }
li > svg { flex: none; color: var(--accent-dark) }
.what { flex: 1; min-width: 0; display: grid; overflow-wrap: anywhere }
.aw-foot { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; padding-top: 14px; border-top: 1px solid var(--divider) }
.aw-foot small { flex: 1 1 260px; font-size: 14px }
.aw-foot .btn { gap: 8px }
@media (max-width: 640px) { .aw-form { grid-template-columns: 1fr } }
</style>
