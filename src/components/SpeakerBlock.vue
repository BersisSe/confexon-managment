<script setup lang="ts">
import { ArrowRight } from 'lucide-vue-next'
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { fmt, left } from '@/lib/time'
import * as ops from '@/lib/speakerOps'
import { db } from '@/lib/db'
import { pushUndo } from '@/lib/undo'
import SpeakerStage from './SpeakerStage.vue'
import SpeakerAdd from './SpeakerAdd.vue'
import RightOfReply from './RightOfReply.vue'
import CaucusFit from './CaucusFit.vue'
import type { Delegate, Speaker, Status } from '@/lib/types'

const props = defineProps<{
  sessionId: string
  motionId: string
  list: 'mod' | 'single'
  delegates: Delegate[]
  attendance: Record<string, Status>
  speakers: Speaker[]
  now: number
  seconds: number
  motionElapsed?: number
  // The whole moderated caucus, to say how many speeches fit.
  totalSeconds?: number
  official: boolean
}>()
const { t } = useI18n()
const manage = ref(false)
// Until the first speech starts, the caucus opens on the list builder.
const ready = ref(false)
// The speech that emptied a moderated caucus list: until it is reopened, stay on
// the builder, so more countries can use the time that is left.
const ranOut = ref('')
const setup = computed(() => {
  if (ready.value) return false
  if (ranOut.value && !queue.value.some((s) => s.id === ranOut.value)) return true
  return !props.speakers.some((s) => s.list === props.list && s.motion_id === props.motionId && (s.finished_at || s.running_since || s.elapsed_ms > 0))
})

const byId = computed(() => Object.fromEntries(props.delegates.map((d) => [d.id, d])))
const queue = computed(() =>
  props.speakers
    .filter((s) => s.list === props.list && s.motion_id === props.motionId && !s.finished_at)
    .sort((a, b) => a.position - b.position),
)
const current = computed(() => queue.value[0] ?? null)
const upcoming = computed(() => queue.value.slice(1))
const remaining = computed(() =>
  current.value
    ? left(current.value.duration_seconds * 1000, current.value.elapsed_ms, current.value.running_since, props.now)
    : props.seconds * 1000,
)
const presentDelegates = computed(() => props.delegates.filter((d) => props.attendance[d.id] && props.attendance[d.id] !== 'absent'))
const canAdd = computed(() => props.list === 'mod' || queue.value.length === 0)
const country = (s: Speaker) => byId.value[s.delegate_id]?.country ?? '—'

function add(d: Delegate) {
  ops.addSpeaker(props.sessionId, d.id, props.seconds, props.speakers, t('undo.addSpeaker', { c: d.country }), {
    list: props.list, motion_id: props.motionId,
  })
}
const previous = computed(() => ops.lastFinished(props.speakers, props.list, props.motionId))
const openFloor = () => { ready.value = true }
// The only speaker was taken off (or undone) before anyone spoke: back to the builder.
watch(() => queue.value.length, (n) => { if (!n && !previous.value) ready.value = false })
// Caucus seconds not yet used; speeches often end early, so more may fit than planned.
const secondsLeft = computed(() => Math.max(0, Math.round((props.totalSeconds ?? 0) - (props.motionElapsed ?? 0) / 1000)))
watch(() => (props.list === 'mod' && !queue.value.length && secondsLeft.value > 0 ? previous.value?.id : ''), (id) => {
  if (!id) return
  ranOut.value = id
  ready.value = false
  manage.value = false
}, { immediate: true })
function goBack() {
  const s = previous.value
  if (!s) return
  const label = t('undo.previousSpeaker', { c: country(s) })
  const undoCharge = charge(s, -Math.min(s.elapsed_ms, s.duration_seconds * 1000))
  const undoSpeaker = ops.reopen(s, queue.value)
  let undoTotal = () => {}
  if (props.list === 'mod' && !s.right_of_reply) {
    // Give back the caucus time that next() took off for this speaker.
    const used = Math.min(s.elapsed_ms, s.duration_seconds * 1000)
    const before = props.motionElapsed ?? 0
    db.update('cmd_motions', { elapsed_ms: Math.max(0, before - used) }, { id: props.motionId })
    undoTotal = () => db.update('cmd_motions', { elapsed_ms: before }, { id: props.motionId })
  }
  pushUndo(label, () => { undoTotal(); undoSpeaker(); undoCharge() })
}
function next() {
  const s = current.value
  if (!s) return
  const label = t('undo.nextSpeaker', { c: country(s) })
  const undoCharge = charge(s, Math.min(ops.elapsedNow(s), s.duration_seconds * 1000))
  const undoSpeaker = ops.finishRaw(s)
  let undoTotal = () => {}
  if (props.list === 'mod' && !s.right_of_reply) {
    // The time actually used (capped at the allotted time) is taken off the caucus total.
    const used = Math.min(ops.elapsedNow(s), s.duration_seconds * 1000)
    const prev = props.motionElapsed ?? 0
    db.update('cmd_motions', { elapsed_ms: prev + used }, { id: props.motionId })
    undoTotal = () => db.update('cmd_motions', { elapsed_ms: prev }, { id: props.motionId })
  }
  pushUndo(label, () => { undoTotal(); undoSpeaker(); undoCharge() })
}

// Right of reply (moderated caucus).
const replyOpen = ref(false)
// Who a reply could take time from, and how much is not already promised to other replies.
const donor = computed(() => queue.value.find((s) => !s.right_of_reply) ?? null)
const donorLeft = computed(() => {
  const s = donor.value
  if (!s || s.elapsed_ms <= 0 && !s.running_since) return 0
  const promised = queue.value
    .filter((r) => r.right_of_reply && r.yielded_from === s.delegate_id)
    .reduce((sum, r) => sum + r.duration_seconds, 0)
  return Math.max(0, Math.floor(left(s.duration_seconds * 1000, s.elapsed_ms, s.running_since, props.now) / 1000) - promised)
})
// Adds (or gives back) a reply's used time on the speaker who lent it. Returns the revert.
function charge(reply: Speaker, ms: number) {
  if (!reply.right_of_reply || !reply.yielded_from) return () => {}
  const s = queue.value.find((x) => !x.right_of_reply && x.delegate_id === reply.yielded_from)
  if (!s) return () => {}
  const before = s.elapsed_ms
  db.update('cmd_speakers', { elapsed_ms: Math.max(0, Math.min(s.duration_seconds * 1000, before + ms)) }, { id: s.id })
  return () => db.update('cmd_speakers', { elapsed_ms: before }, { id: s.id })
}
// The speaker a reply cut off, shown behind the replier.
const interrupted = computed(() => {
  if (!current.value?.right_of_reply) return null
  const s = queue.value.find((x) => !x.right_of_reply)
  return s && s.elapsed_ms > 0 ? country(s) : null
})
// No right of reply outside official session; an open panel closes too.
watch(() => props.official, (on) => { if (!on) replyOpen.value = false })
function openReply() {
  if (!props.official) return
  // The floor stops as soon as a reply is asked for.
  if (current.value?.running_since) ops.toggleTimer(current.value)
  replyOpen.value = true
}
function grantReply(d: Delegate, seconds: number, fromSpeaker: boolean) {
  const from = fromSpeaker ? donor.value?.delegate_id ?? null : null
  ops.rightOfReply(props.sessionId, props.motionId, d.id, seconds, queue.value, t('undo.rightOfReply', { c: d.country }), from)
  replyOpen.value = false
  ready.value = true // the reply takes the floor at once
}
</script>

<template>
  <div v-if="setup" class="sb-setup rise">
    <div class="sb-head">
      <h2>{{ t('session.addSpeakers') }}</h2>
      <div class="sb-acts">
        <!-- A reply to the last speech can still be asked for here. -->
        <button v-if="ranOut" class="lang" :disabled="!official" @click="openReply">{{ t('session.rightOfReply') }}</button>
        <button class="btn sb-go" :disabled="!queue.length" @click="openFloor">{{ t('session.startSpeeches') }}<ArrowRight :size="18" /></button>
      </div>
    </div>
    <CaucusFit v-if="totalSeconds" class="sb-fit" :total="totalSeconds" :time-left="secondsLeft" :each="seconds" :listed="queue.filter((s) => !s.right_of_reply).length" />
    <SpeakerAdd
      :delegates="presentDelegates" :by-id="byId" :queue="queue"
      :closed-text="canAdd ? undefined : t('modes.singleTaken')" @add="add"
      @move="(s, dir) => ops.moveSpeaker(queue, s, dir, t('undo.moveSpeaker'))"
      @remove="(s) => ops.removeSpeaker(s, t('undo.removeSpeaker', { c: country(s) }))"
    >
      <template v-if="$slots.picker" #picker><slot name="picker" :open-floor="openFloor" /></template>
    </SpeakerAdd>
  </div>
  <div v-else>
    <SpeakerStage
      :current="current ? country(current) : null"
      :clock="fmt(remaining)"
      :total="fmt((current?.duration_seconds ?? seconds) * 1000)"
      :total-ms="(current?.duration_seconds ?? seconds) * 1000"
      :remaining-ms="remaining"
      :running="!!current?.running_since"
      :next="upcoming.map(country)"
      :show-next="list === 'mod'"
      :reply="!!current?.right_of_reply"
      :can-reply="list === 'mod'"
      :reply-blocked="official ? undefined : t('session.replyUnofficial')"
      :behind="interrupted"
      @reply="openReply"
      :done-label="list === 'single' ? t('modes.done') : undefined"
      @play="current && ops.toggleTimer(current)"
      @reset="current && ops.resetTimer(current, t('undo.resetTimer'))"
      @adjust="(s) => current && ops.adjustTime(current, s, t('undo.adjustTime'))"
      @done="next"
      :can-previous="!!previous"
      @previous="goBack"
    />

    <div class="manage">
      <button class="lang" :aria-expanded="manage" @click="manage = !manage">
        {{ manage ? t('session.hideManage') : t('session.manage') }}
      </button>
    </div>

    <SpeakerAdd
      v-if="manage" class="rise" :delegates="presentDelegates" :by-id="byId" :queue="upcoming" :first-number="2"
      :closed-text="canAdd ? undefined : t('modes.singleTaken')" @add="add"
      @move="(s, dir) => ops.moveSpeaker(queue, s, dir, t('undo.moveSpeaker'))"
      @remove="(s) => ops.removeSpeaker(s, t('undo.removeSpeaker', { c: country(s) }))"
    />
  </div>

  <RightOfReply
    v-if="replyOpen" :delegates="presentDelegates" :speaker-left="donorLeft"
    @grant="grantReply" @close="replyOpen = false"
  />
</template>

<style scoped>
.sb-setup { margin-top: 18px }
.sb-head { display: flex; justify-content: space-between; align-items: center; gap: 12px; flex-wrap: wrap; margin-bottom: 12px }
.sb-head h2 { margin: 0 }
.sb-acts { display: flex; align-items: center; gap: 8px }
.sb-fit { margin-bottom: 12px }
.sb-go { gap: 8px; border-radius: 999px }
.manage { display: flex; justify-content: flex-end; margin: 12px 0 }
</style>
