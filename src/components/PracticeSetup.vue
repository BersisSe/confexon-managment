<script setup lang="ts">
// Set up a committee by hand: type it in or load a Confexon JSON file. Used
// without an account and for self-made (local) committees.
import { Download, Upload } from 'lucide-vue-next'
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { encodeSchema, parseSchema, splitSeats, type CommitteeSchema, type SeatFlags } from '@/lib/committeeSchema'

defineProps<{ title?: string }>()
const emit = defineEmits<{ start: [setup: { name: string; topic: string; seats: string[]; flags?: SeatFlags }] }>()
const { t } = useI18n()

// Kept on this device, so a reload does not lose the work.
const KEY = 'cmd-practice-v1'
function stored(): CommitteeSchema {
  try { return parseSchemaDraft(localStorage.getItem(KEY)) } catch { return blank() }
}
const blank = (): CommitteeSchema => ({ category: 'MUN', committees: [{ name: '', topic: '', seats: [] }] })
function parseSchemaDraft(raw: string | null): CommitteeSchema {
  const d = JSON.parse(raw ?? 'null')
  return d?.committees?.length ? d : blank()
}

const schema = ref<CommitteeSchema>(stored())
const index = ref(0)
const sideIndex = ref(0)
const committee = computed(() => schema.value.committees[index.value]!)
const side = computed(() => committee.value.sides?.[sideIndex.value])
// Seats live on the cabinet when the committee has cabinets.
const holder = computed(() => side.value ?? committee.value)

const seatText = ref('')
const showSeats = () => (seatText.value = (holder.value.seats ?? []).join('\n'))
watch(holder, showSeats, { immediate: true })
function typeSeats() {
  holder.value.seats = splitSeats(seatText.value)
}
watch(schema, (s) => {
  try { localStorage.setItem(KEY, JSON.stringify(s)) } catch { /* storage unavailable */ }
}, { deep: true })

const error = ref('')
async function load(ev: Event) {
  const input = ev.target as HTMLInputElement
  const file = input.files?.[0]
  if (!file) return
  error.value = ''
  try {
    const next = parseSchema(await file.text())
    index.value = 0
    sideIndex.value = 0
    schema.value = next
  } catch (e) {
    const code = (e as Error).message
    error.value = t('practice.error.' + (['json', 'schema', 'empty'].includes(code) ? code : 'json'))
  }
  input.value = ''
}

const named = computed(() => schema.value.committees.every((c) => c.name.trim()))
function save() {
  const url = URL.createObjectURL(new Blob([encodeSchema(schema.value)], { type: 'application/json' }))
  const a = document.createElement('a')
  a.href = url
  a.download = `${schema.value.committees.length === 1 ? committee.value.name.trim() : 'committees'}.json`
  a.click()
  URL.revokeObjectURL(url)
}

function start() {
  const list = holder.value.seats ?? []
  if (!list.length) return
  const name = [committee.value.name.trim() || t('practice.unnamed'), side.value?.name].filter(Boolean).join(' - ')
  emit('start', { name, topic: committee.value.topic?.trim() ?? '', seats: [...list], flags: committee.value.flags && { ...committee.value.flags } })
}
</script>

<template>
  <form class="card pr" @submit.prevent="start">
    <div class="pr-head">
      <h1>{{ title ?? t('practice.title') }}</h1>
      <label class="lang pr-file">
        <Upload :size="16" />{{ t('practice.load') }}
        <input type="file" accept=".json,application/json" @change="load" />
      </label>
      <button type="button" class="lang" :disabled="!named" @click="save"><Download :size="16" />{{ t('practice.export') }}</button>
    </div>
    <p v-if="error" class="err" role="alert">{{ error }}</p>

    <label v-if="schema.committees.length > 1">{{ t('practice.pick') }}
      <select v-model="index" @change="sideIndex = 0">
        <option v-for="(c, i) in schema.committees" :key="i" :value="i">{{ c.name }}</option>
      </select>
    </label>
    <label v-if="committee.sides?.length">{{ t('practice.side') }}
      <select v-model="sideIndex">
        <option v-for="(s, i) in committee.sides" :key="i" :value="i">{{ s.name }}</option>
      </select>
    </label>

    <label>{{ t('practice.name') }}<input v-model="committee.name" /></label>
    <label>{{ t('practice.topic') }}<input v-model="committee.topic" /></label>
    <label>{{ t('practice.seats') }}
      <textarea v-model="seatText" rows="10" :placeholder="t('practice.seatsHint')" @input="typeSeats" @blur="showSeats" />
    </label>

    <button class="btn" :disabled="!holder.seats?.length">{{ t('practice.start', { n: holder.seats?.length ?? 0 }) }}</button>
  </form>
</template>

<style scoped>
.pr { display: grid; gap: 14px; width: min(640px, 100%); max-width: none; margin: 24px auto; padding: 24px }
.pr-head { display: flex; flex-wrap: wrap; align-items: center; gap: 10px }
.pr-head h1 { margin: 0; flex: 1 }
.pr label { display: grid; gap: 6px; font-weight: 700 }
.pr input, .pr select, .pr textarea { font: inherit; font-weight: 400 }
.pr textarea { resize: vertical }
.pr label.pr-file { display: inline-flex; align-items: center; position: relative; cursor: pointer }
.pr-file input { position: absolute; inset: 0; opacity: 0; cursor: pointer }
.pr-file:focus-within { box-shadow: var(--ring) }
</style>
