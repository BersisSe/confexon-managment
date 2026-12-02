<script setup lang="ts">
import CountryFlag from '@/components/CountryFlag.vue'
import { GripHorizontal, Reply, Search, X } from 'lucide-vue-next'
import { computed, nextTick, onMounted, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import type { Delegate } from '@/lib/types'

// A floating, movable panel, so the chair still sees the floor while granting.
const props = defineProps<{
  delegates: Delegate[]
  // Seconds the current speaker can still give away; 0 when nobody can.
  speakerLeft: number
}>()
const emit = defineEmits<{ close: []; grant: [delegate: Delegate, seconds: number, fromSpeaker: boolean] }>()
const { t } = useI18n()

// Committees differ on whose time a reply uses; remember what this one does.
const KEY = 'cmd-rtr-from-speaker'
function stored() {
  try { return localStorage.getItem(KEY) === '1' } catch { return false }
}
const fromSpeaker = ref(stored())
function setMode(v: boolean) {
  fromSpeaker.value = v
  try { localStorage.setItem(KEY, v ? '1' : '0') } catch { /* storage unavailable */ }
}

const times = [15, 30, 60]
const seconds = ref(30)
const query = ref('')
const picked = ref<Delegate | null>(null)
const matches = computed(() => {
  const q = query.value.trim().toLocaleLowerCase()
  return !q || picked.value ? [] : props.delegates.filter((d) => d.country.toLocaleLowerCase().includes(q)).slice(0, 5)
})
function pick(d: Delegate) {
  picked.value = d
  query.value = d.country
}

// In speaker's-time mode the reply cannot be longer than what the speaker has left.
const given = computed(() => (fromSpeaker.value ? Math.min(seconds.value, props.speakerLeft) : seconds.value))
const canGrant = computed(() => !!picked.value && given.value > 0)
// Arrow keys move through the matches, Enter takes the highlighted one.
const active = ref(0)
function move(d: number) {
  const n = matches.value.length
  if (n) active.value = (active.value + d + n) % n
}
function typed() {
  picked.value = null
  active.value = 0
}
function clear() {
  picked.value = null
  query.value = ''
  nextTick(() => input.value?.focus())
}
function submit() {
  const m = matches.value[active.value]
  if (!picked.value && m) return pick(m)
  if (canGrant.value) emit('grant', picked.value!, given.value, fromSpeaker.value)
}

const input = ref<HTMLInputElement | null>(null)
onMounted(() => nextTick(() => input.value?.focus()))

// Drag by the title bar.
const box = ref<HTMLElement | null>(null)
const offset = reactive({ x: 0, y: 0 })
let from: { x: number; y: number; rect: DOMRect } | null = null
function dragStart(e: PointerEvent) {
  if ((e.target as HTMLElement).closest('button')) return
  from = { x: e.clientX - offset.x, y: e.clientY - offset.y, rect: box.value!.getBoundingClientRect() }
  ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
}
function drag(e: PointerEvent) {
  if (!from) return
  // Keep the whole panel on screen.
  const clamp = (v: number, min: number, max: number) => Math.min(max, Math.max(min, v))
  const { rect } = from
  const homeLeft = rect.left - offset.x
  const homeTop = rect.top - offset.y
  offset.x = clamp(e.clientX - from.x, -homeLeft, innerWidth - rect.width - homeLeft)
  offset.y = clamp(e.clientY - from.y, -homeTop, innerHeight - rect.height - homeTop)
}
</script>

<template>
  <Teleport to="body">
    <div
      ref="box" class="rtr" data-rtr role="dialog" :aria-label="t('session.rightOfReply')"
      :style="{ translate: `${offset.x}px ${offset.y}px` }" @keydown.esc="emit('close')"
    >
      <header @pointerdown="dragStart" @pointermove="drag" @pointerup="from = null" @pointercancel="from = null">
        <GripHorizontal :size="18" aria-hidden="true" />
        <Reply :size="18" aria-hidden="true" />
        <strong>{{ t('session.rightOfReply') }}</strong>
        <button type="button" :aria-label="t('modes.cancel')" @click="emit('close')"><X :size="18" /></button>
      </header>
      <form @submit.prevent="submit">
        <div v-if="picked" class="chosen">
          <CountryFlag :name="picked.country" />
          <strong>{{ picked.country }}</strong>
          <button type="button" :aria-label="t('session.typeCountry')" @click="clear"><X :size="16" /></button>
        </div>
        <template v-else>
          <label class="search">
            <Search :size="16" aria-hidden="true" />
            <input
              ref="input" v-model="query" :placeholder="t('session.typeCountry')" :aria-label="t('roster.country')" autocomplete="off"
              @input="typed" @keydown.down.prevent="move(1)" @keydown.up.prevent="move(-1)"
            />
          </label>
          <ul v-if="matches.length">
            <li v-for="(d, i) in matches" :key="d.id">
              <button type="button" :class="{ active: i === active }" @click="pick(d)"><CountryFlag :name="d.country" />{{ d.country }}</button>
            </li>
          </ul>
        </template>
        <span class="lbl">{{ t('session.replyFor') }}</span>
        <div class="seg" role="group" :aria-label="t('modes.speakerSeconds')">
          <button v-for="s in times" :key="s" type="button" :class="{ on: seconds === s }" :aria-pressed="seconds === s" @click="seconds = s">{{ s }}s</button>
        </div>
        <span class="lbl">{{ t('session.replyTime') }}</span>
        <div class="seg" role="group" :aria-label="t('session.replyTime')">
          <button type="button" :class="{ on: !fromSpeaker }" :aria-pressed="!fromSpeaker" @click="setMode(false)">{{ t('session.ownTime') }}</button>
          <button type="button" :class="{ on: fromSpeaker }" :aria-pressed="fromSpeaker" @click="setMode(true)">{{ t('session.speakerTime') }}</button>
        </div>
        <p>{{ fromSpeaker ? (speakerLeft ? t('session.speakerTimeHelp', { n: given }) : t('session.noSpeakerTime')) : t('session.ownTimeHelp') }}</p>
        <button class="grant" :disabled="!canGrant"><Reply :size="18" />{{ t('session.grantReply') }}</button>
      </form>
    </div>
  </Teleport>
</template>

<style scoped>
.rtr { position: fixed; z-index: 60; right: 16px; bottom: 84px; width: min(340px, calc(100vw - 32px)); max-height: calc(100vh - 100px); overflow: auto; background: var(--white); border: 1px solid var(--divider); border-radius: 20px; box-shadow: var(--shadow-lg); animation: rtr-in .18s var(--ease-out) }
@keyframes rtr-in { from { opacity: 0; translate: 0 10px; scale: .97 } }
@media (prefers-reduced-motion: reduce) { .rtr { animation: none } }
header { display: flex; align-items: center; gap: 8px; padding: 10px 10px 10px 14px; background: var(--accent-soft); color: var(--accent-dark); cursor: move; touch-action: none; user-select: none }
header strong { flex: 1; font-family: var(--font-display); font-size: 1.05rem }
header button, .chosen button { display: grid; place-items: center; width: 30px; height: 30px; border: 0; border-radius: 50%; background: none; color: inherit; cursor: pointer }
header button:hover, .chosen button:hover { background: var(--cream-deep) }
form { display: grid; gap: 8px; padding: 14px; max-width: none }
.search { display: flex; align-items: center; gap: 8px; margin: 0; padding: 0 12px; border: 1px solid var(--divider); border-radius: 12px; color: var(--text-tertiary) }
.search:focus-within { border-color: var(--accent) }
.search input { flex: 1; min-width: 0; margin: 0; padding: 11px 0; border: 0; background: none; box-shadow: none }
.chosen { display: flex; align-items: center; gap: 8px; padding: 7px 8px 7px 12px; border: 1px solid var(--accent); border-radius: 12px }
.chosen strong { flex: 1; overflow-wrap: anywhere }
ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 2px }
li button { width: 100%; text-align: left; padding: 7px 12px; border: 0; border-radius: 10px; background: none; color: var(--text); font: inherit; font-weight: 600; cursor: pointer }
li button:hover, li button.active { background: var(--cream-deep) }
.lbl { margin-top: 4px; font-size: 12px; font-weight: 700; letter-spacing: .08em; text-transform: uppercase; color: var(--text-tertiary) }
.seg { display: flex; gap: 4px; padding: 4px; border-radius: 14px; background: var(--cream-deep) }
.seg button { flex: 1; min-height: 36px; padding: 4px 6px; border: 0; border-radius: 10px; background: none; color: var(--text-muted); font: inherit; font-size: 14px; font-weight: 700; line-height: 1.2; cursor: pointer }
.seg button.on { background: var(--accent); color: #fff; box-shadow: var(--shadow-sm) }
p { margin: 0; font-size: 13px; color: var(--text-muted) }
.grant { display: flex; align-items: center; justify-content: center; gap: 8px; min-height: 46px; margin-top: 4px; border: 0; border-radius: 999px; background: var(--accent); color: #fff; font: inherit; font-weight: 700; cursor: pointer }
.grant:disabled { opacity: .45; cursor: default }
</style>
