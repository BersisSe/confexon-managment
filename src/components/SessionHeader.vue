<script setup lang="ts">
// The chair's one header: agenda, attendance, session mode and the rarer actions.
import { Ellipsis, Pencil } from 'lucide-vue-next'
import { nextTick, onBeforeUnmount, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'

const props = defineProps<{
  agenda: string | null
  // Shown instead while there is no agenda.
  stageName: string
  counts: { present: number; voting: number; absent: number }
  official: boolean
  rolling: boolean
  // False during the first roll call, which cannot be skipped.
  canRoll: boolean
  canOpening: boolean
}>()
const emit = defineEmits<{ agenda: [value: string | null]; mode: []; roll: []; opening: []; end: []; close: [] }>()
const { t } = useI18n()

const editing = ref(false)
const draft = ref('')
const input = ref<HTMLInputElement | null>(null)
async function edit() {
  more.value = false
  draft.value = props.agenda ?? ''
  editing.value = true
  await nextTick()
  input.value?.select()
}
function save() {
  editing.value = false
  const next = draft.value.trim() || null
  if (next !== props.agenda) emit('agenda', next)
}

// The "…" menu closes on an outside press, Esc, tabbing away or a pick.
const more = ref(false)
const wrap = ref<HTMLElement | null>(null)
const dots = ref<HTMLButtonElement | null>(null)
function onDown(e: PointerEvent) {
  if (!wrap.value?.contains(e.target as Node)) more.value = false
}
onMounted(() => document.addEventListener('pointerdown', onDown))
onBeforeUnmount(() => document.removeEventListener('pointerdown', onDown))
function onFocusOut(e: FocusEvent) {
  if (e.relatedTarget && !wrap.value?.contains(e.relatedTarget as Node)) more.value = false
}
function escape() {
  more.value = false
  dots.value?.focus()
}
function pick(what: 'roll' | 'end' | 'close') {
  more.value = false
  if (what === 'roll') emit('roll')
  else if (what === 'end') emit('end')
  else emit('close')
}
</script>

<template>
  <header class="sh card">
    <form v-if="editing" class="sh-edit" @submit.prevent="save" @keydown.esc="editing = false">
      <input ref="input" v-model="draft" :placeholder="t('session.agendaPlaceholder')" :aria-label="t('session.agenda')" />
      <button class="btn small">{{ t('session.save') }}</button>
      <button type="button" class="lang" @click="editing = false">{{ t('modes.cancel') }}</button>
    </form>
    <button v-else type="button" class="sh-agenda" :title="t('session.setAgenda')" @click="edit">
      <small>{{ agenda ? t('session.agenda') : t('session.setAgenda') }} <Pencil :size="12" aria-hidden="true" /></small>
      <strong>{{ agenda || stageName }}</strong>
    </button>

    <slot />

    <button
      type="button" class="sh-tally" :class="{ on: rolling }" :disabled="!canRoll" :aria-pressed="rolling" :title="t('session.rollCall')"
      :aria-label="`${t('session.rollCall')}: ${counts.present} ${t('session.present')}, ${counts.voting} ${t('session.voting')}, ${counts.absent} ${t('session.absent')}`"
      @click="emit('roll')"
    >
      <span class="p" :title="t('session.present')"><b>{{ counts.present }}</b><span>{{ t('session.present') }}</span></span>
      <span class="v" :title="t('session.voting')"><b>{{ counts.voting }}</b><span>{{ t('session.voting') }}</span></span>
      <span class="a" :title="t('session.absent')"><b>{{ counts.absent }}</b><span>{{ t('session.absent') }}</span></span>
    </button>

    <div class="sh-mode" role="group" :aria-label="t('session.modeToggle')">
      <button type="button" class="open" :aria-pressed="!official" @click="official && emit('mode')">{{ t('session.unofficial') }}</button>
      <button type="button" class="shut" :aria-pressed="official" @click="official || emit('mode')">{{ t('session.official') }}</button>
    </div>

    <button v-if="canOpening" type="button" class="btn small" @click="emit('opening')">{{ t('opening.take') }}</button>

    <div ref="wrap" class="sh-more" @keydown.esc="escape" @focusout="onFocusOut">
      <button ref="dots" type="button" class="sh-dots" :aria-expanded="more" :aria-label="t('session.more')" :title="t('session.more')" @click="more = !more">
        <Ellipsis :size="20" aria-hidden="true" />
      </button>
      <div v-if="more" class="sh-menu rise">
        <button type="button" @click="edit">{{ t('session.setAgenda') }}</button>
        <button v-if="canRoll" type="button" @click="pick('roll')">{{ t('session.rollCall') }}</button>
        <hr />
        <button type="button" class="danger" @click="pick('end')">{{ t('session.end') }}</button>
        <button type="button" class="danger" @click="pick('close')">{{ t('session.closeCommittee') }}</button>
      </div>
    </div>
  </header>
</template>

<style scoped>
.sh { display: flex; align-items: center; flex-wrap: wrap; gap: 10px; margin: 0 0 14px; padding: 8px 10px }
.sh-agenda { flex: 1 1 240px; min-width: 0; display: grid; justify-items: start; padding: 2px 10px; border: 0; border-radius: var(--radius); background: none; color: inherit; font: inherit; text-align: left; cursor: pointer }
.sh-agenda:hover { background: var(--cream-deep) }
.sh-agenda small { display: inline-flex; align-items: center; gap: 6px; color: var(--text-tertiary); font-size: 13px; font-weight: 600 }
.sh-agenda strong { max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-family: var(--font-display); font-size: clamp(1.25rem, 2.2vw, 1.75rem); line-height: 1.2 }
.sh-edit { flex: 1 1 320px; display: flex; gap: 8px; max-width: none }
.sh-edit input { flex: 1; min-width: 0 }
.sh-tally { display: flex; align-items: center; gap: 16px; min-height: 44px; padding: 0 18px; border: 1px solid var(--divider); border-radius: 999px; background: none; font: inherit; font-size: 13px; font-weight: 600; cursor: pointer }
.sh-tally:hover:not(:disabled), .sh-tally.on { background: var(--cream-deep) }
.sh-tally:disabled { cursor: default }
.sh-tally > span { display: inline-flex; align-items: baseline; gap: 6px }
.sh-tally b { font-size: 18px }
.sh-tally .p { color: var(--success-text) }
.sh-tally .v { color: var(--info) }
.sh-tally .a { color: var(--danger) }
.sh-mode { display: flex; gap: 2px; padding: 3px; border: 1px solid var(--divider); border-radius: 999px; background: var(--field) }
.sh-mode button { min-height: 36px; padding: 0 14px; border: 0; border-radius: 999px; background: none; color: var(--text-tertiary); font: inherit; font-size: 13px; font-weight: 700; cursor: pointer }
/* Same colours as the management view: green may be entered, red may not. */
.sh-mode .open[aria-pressed='true'] { background: var(--success-soft); color: var(--success-text) }
.sh-mode .shut[aria-pressed='true'] { background: var(--danger-soft); color: var(--danger) }
.sh .btn { min-height: 44px }
.sh-more { position: relative }
.sh-dots { display: grid; place-items: center; width: 44px; height: 44px; border: 1px solid var(--divider); border-radius: 999px; background: none; color: var(--text); cursor: pointer }
.sh-dots:hover, .sh-dots[aria-expanded='true'] { background: var(--cream-deep) }
.sh-menu { position: absolute; z-index: 40; top: calc(100% + 8px); right: 0; display: grid; min-width: 230px; padding: 6px; border: 1px solid var(--divider); border-radius: var(--radius); background: var(--white); box-shadow: var(--shadow-lg) }
.sh-menu button { min-height: 42px; padding: 0 12px; border: 0; border-radius: 6px; background: none; color: var(--text); font: inherit; font-weight: 600; text-align: left; cursor: pointer }
.sh-menu button:hover { background: var(--cream-deep) }
.sh-menu .danger { color: var(--danger) }
.sh-menu .danger:hover { background: var(--danger-soft) }
.sh-menu hr { width: 100%; margin: 6px 0; border: 0; border-top: 1px solid var(--divider) }
/* Narrow screens keep the numbers; their colours and tooltips name them. */
@media (max-width: 1200px) { .sh-tally > span > span { display: none } }
/* Portrait tablets: the agenda takes its own row instead of being cut off. */
@media (max-width: 960px) { .sh-agenda, .sh-edit { flex-basis: 100% } }
</style>
