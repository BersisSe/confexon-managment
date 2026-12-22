<script setup lang="ts">
// Event admins sign and send the committees' awards. Superadmins may also
// change or withdraw a pick.
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { Fingerprint, MonitorOff } from 'lucide-vue-next'
import { supabase } from '@/lib/supabase'
import { ask } from '@/lib/confirm'
import { useAuth } from '@/stores/auth'
import LoadingScreen from '@/components/LoadingScreen.vue'

interface Award {
  id: string; event_id: string; committee_id: string; committee_name: string; title: string
  delegate_name: string; country: string; status: 'draft' | 'submitted' | 'released'
  signer_name: string | null; released_at: string | null; signature: string | null; events: { title: string } | null
}
const { t, locale } = useI18n()
const auth = useAuth()
const awards = ref<Award[]>([])
const runs = ref(new Set<string>())
const superadmin = ref(false)
const loading = ref(true)
const busy = ref(false)
const error = ref('')

async function load() {
  const { data, error: e } = await supabase.from('cmd_awards')
    .select('id, event_id, committee_id, committee_name, title, delegate_name, country, status, signer_name, released_at, signature, events(title)')
    .order('committee_name').order('created_at')
  if (e) { error.value = t('awards.loadFailed'); return }
  awards.value = data as unknown as Award[]
}
onMounted(async () => {
  const uid = auth.session!.user.id
  const [a, o, p] = await Promise.all([
    supabase.from('event_admins').select('event_id').eq('user_id', uid),
    supabase.from('events').select('id').eq('owner_id', uid),
    supabase.from('profiles').select('role').eq('id', uid).single(),
    load(),
  ])
  runs.value = new Set([...(a.data ?? []).map((x) => x.event_id as string), ...(o.data ?? []).map((x) => x.id as string)])
  superadmin.value = String(p.data?.role ?? '').toLowerCase() === 'superadmin'
  loading.value = false
})

// Only conferences this account signs for, or may override.
const events = computed(() => {
  const map = new Map<string, { id: string; title: string; waiting: Award[]; committees: { id: string; name: string; awards: Award[] }[] }>()
  for (const a of awards.value) {
    if (!superadmin.value && !runs.value.has(a.event_id)) continue
    const e = map.get(a.event_id) ?? { id: a.event_id, title: a.events?.title ?? '—', waiting: [], committees: [] }
    let c = e.committees.find((x) => x.id === a.committee_id)
    if (!c) e.committees.push((c = { id: a.committee_id, name: a.committee_name, awards: [] }))
    c.awards.push(a)
    if (a.status === 'submitted') e.waiting.push(a)
    map.set(a.event_id, e)
  }
  return [...map.values()]
})

async function run(fn: string, args: Record<string, unknown>) {
  busy.value = true
  error.value = ''
  const { error: e } = await supabase.rpc(fn, args)
  if (e) error.value = t('awards.failed')
  await load()
  busy.value = false
  return !e
}
async function sign(waiting: Award[]) {
  if (!(await ask({ title: t('awards.signConfirm', { n: waiting.length }), text: t('awards.signHelp'), yes: t('awards.sign') }))) return
  await run('cmd_award_sign', { p_ids: waiting.map((a) => a.id) })
}

// Superadmin edit of one award.
const editing = ref<{ id: string; title: string; delegate: string } | null>(null)
const roster = ref<{ id: string; display_name: string; country: string }[]>([])
async function edit(a: Award) {
  editing.value = { id: a.id, title: a.title, delegate: '' }
  const { data } = await supabase.rpc('cmd_award_delegates', { p_committee: a.committee_id })
  roster.value = data ?? []
}
async function save() {
  const x = editing.value!
  if (await run('cmd_award_override', { p_id: x.id, p_title: x.title, p_delegate: x.delegate || null })) editing.value = null
}
async function withdraw(a: Award) {
  if (!(await ask({ title: t('awards.withdrawConfirm', { title: a.title, name: a.delegate_name }), yes: t('awards.withdraw'), danger: true }))) return
  await run('cmd_award_override', { p_id: a.id, p_delete: true })
}
// A chair who forgot their awards PIN sets a new one after this.
const resetEmail = ref('')
const resetNote = ref('')
async function resetPin() {
  const { data, error: e } = await supabase.rpc('cmd_award_pin_reset', { p_email: resetEmail.value })
  resetNote.value = t(e ? 'awards.failed' : data ? 'awards.resetDone' : 'awards.resetNone')
  if (data) resetEmail.value = ''
}
const day = (s: string) => new Date(s).toLocaleDateString(locale.value)
</script>

<template>
  <section>
    <h1>{{ t('awards.title') }}</h1>
    <p class="aw-warn"><MonitorOff :size="20" aria-hidden="true" />{{ t('awards.noProjector') }}</p>
    <LoadingScreen v-if="loading" />
    <template v-else>
      <p v-if="error" class="err" role="alert">{{ error }}</p>
      <p v-if="!events.length && !error" class="muted">{{ t('awards.nothing') }}</p>
      <template v-for="e in events" :key="e.id">
        <h2>{{ e.title }}</h2>
        <div v-for="c in e.committees" :key="c.id" class="card av">
          <div class="av-head">
            <h3>{{ c.name }}</h3>
            <button v-if="runs.has(e.id) && c.awards.some((a) => a.status === 'submitted')" type="button" class="lang" :disabled="busy" @click="run('cmd_award_send_back', { p_committee: c.id })">{{ t('awards.sendBack') }}</button>
          </div>
          <ul>
            <li v-for="a in c.awards" :key="a.id">
              <form v-if="editing?.id === a.id" class="av-edit" @submit.prevent="save">
                <input v-model="editing.title" maxlength="80" :aria-label="t('awards.name')" required />
                <select v-model="editing.delegate" :aria-label="t('roster.delegate')">
                  <option value="">{{ a.country }}, {{ a.delegate_name }}</option>
                  <option v-for="d in roster" :key="d.id" :value="d.id">{{ d.country }}, {{ d.display_name }}</option>
                </select>
                <button class="btn small" :disabled="busy">{{ t('session.save') }}</button>
                <button type="button" class="lang" @click="editing = null">{{ t('modes.cancel') }}</button>
              </form>
              <template v-else>
                <span class="what">
                  <strong>{{ a.title }}</strong>
                  <small class="muted">{{ a.country }}, {{ a.delegate_name }}</small>
                  <small v-if="a.released_at" class="muted">{{ t('awards.signedBy', { name: a.signer_name, date: day(a.released_at) }) }}</small>
                  <code v-if="a.signature" class="print"><Fingerprint :size="14" aria-hidden="true" />{{ a.signature }}</code>
                </span>
                <span class="tag" :class="{ done: a.status === 'released' }">{{ t('awards.status.' + a.status) }}</span>
                <template v-if="superadmin">
                  <button type="button" class="lang" @click="edit(a)">{{ t('modes.change') }}</button>
                  <button type="button" class="lang end" :disabled="busy" @click="withdraw(a)">{{ t('awards.withdraw') }}</button>
                </template>
              </template>
            </li>
          </ul>
        </div>
        <button v-if="runs.has(e.id) && e.waiting.length" type="button" class="btn av-sign" :disabled="busy" @click="sign(e.waiting)">
          <Fingerprint :size="20" aria-hidden="true" />{{ t('awards.signN', { n: e.waiting.length }) }}
        </button>
      </template>
      <form v-if="superadmin || runs.size" class="card av-reset" @submit.prevent="resetPin">
        <h3>{{ t('awards.resetTitle') }}</h3>
        <input v-model="resetEmail" type="email" :aria-label="t('awards.resetEmail')" :placeholder="t('awards.resetEmail')" autocomplete="off" required />
        <button class="btn small">{{ t('awards.reset') }}</button>
        <p v-if="resetNote" role="status">{{ resetNote }}</p>
      </form>
    </template>
  </section>
</template>

<style scoped>
.aw-warn { display: flex; align-items: center; gap: 10px; margin: 0; padding: 10px 14px; border: 1px solid var(--warn-line); border-radius: var(--radius); background: var(--warn-soft); color: var(--warn-text); font-weight: 700 }
.aw-warn svg { flex: none }
.aw-warn { margin-bottom: 14px }
.av { display: grid; gap: 10px; margin-bottom: 12px }
.av-sign { gap: 10px }
.print { display: inline-flex; align-items: center; gap: 6px; font-size: 13px; color: var(--success-text) }
.av-reset { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; margin-top: 24px; max-width: none }
.av-reset h3, .av-reset p { flex-basis: 100%; margin: 0 }
.av-head { display: flex; justify-content: space-between; align-items: center; gap: 12px }
h3 { margin: 0 }
ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 8px }
li { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; padding: 8px 12px; border: 1px solid var(--divider); border-radius: var(--radius) }
.what { flex: 1; min-width: 180px; display: grid; overflow-wrap: anywhere }
.av-edit { display: flex; flex-wrap: wrap; gap: 8px; width: 100%; max-width: none }
.av-edit input, .av-edit select { flex: 1; min-width: 180px }
</style>
