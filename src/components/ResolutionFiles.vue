<script setup lang="ts">
// A committee's resolution files, kept in the private cmd-resolutions bucket.
import { Download, Upload } from 'lucide-vue-next'
import { onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { supabase } from '@/lib/supabase'

const props = defineProps<{ committeeId: string }>()
const { t, locale } = useI18n()
const BUCKET = 'cmd-resolutions'
const files = ref<{ name: string; created_at: string | null }[]>([])
const busy = ref(false)
const error = ref('')

// Stored as "<timestamp>-<name>"; storage keys only take plain characters.
const shown = (name: string) => name.replace(/^\d+-/, '')
const safe = (name: string) => name.replace(/ı/g, 'i').normalize('NFKD').replace(/[̀-ͯ]/g, '').replace(/[^\w.-]+/g, '_')

async function load() {
  const { data, error: e } = await supabase.storage.from(BUCKET)
    .list(props.committeeId, { sortBy: { column: 'created_at', order: 'desc' } })
  if (e) { error.value = t('reso.loadFailed'); return }
  files.value = data
}
async function upload(ev: Event) {
  const input = ev.target as HTMLInputElement
  const file = input.files?.[0]
  if (!file) return
  busy.value = true
  error.value = ''
  const { error: e } = await supabase.storage.from(BUCKET).upload(`${props.committeeId}/${Date.now()}-${safe(file.name)}`, file)
  busy.value = false
  input.value = ''
  if (e) error.value = t('reso.uploadFailed')
  else await load()
}
async function download(name: string) {
  const { data, error: e } = await supabase.storage.from(BUCKET)
    .createSignedUrl(`${props.committeeId}/${name}`, 60, { download: shown(name) })
  if (e) error.value = t('reso.loadFailed')
  else location.assign(data.signedUrl)
}
onMounted(load)
</script>

<template>
  <div class="rf">
    <ul v-if="files.length">
      <li v-for="f in files" :key="f.name">
        <span>{{ shown(f.name) }} <small class="muted">{{ new Date(f.created_at ?? 0).toLocaleString(locale) }}</small></span>
        <button type="button" class="lang" @click="download(f.name)"><Download :size="16" /> {{ t('reso.download') }}</button>
      </li>
    </ul>
    <p v-else-if="!error" class="muted">{{ t('reso.none') }}</p>
    <label class="lang up">
      <Upload :size="16" /> {{ busy ? t('reso.uploading') : t('reso.upload') }}
      <input type="file" accept=".pdf,.doc,.docx" :disabled="busy" @change="upload" />
    </label>
    <p v-if="error" class="err" role="alert">{{ error }}</p>
  </div>
</template>

<style scoped>
.rf { display: grid; gap: 10px; justify-items: start; margin-bottom: 18px }
ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 6px; width: 100% }
li { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 8px 12px; background: var(--white); border: 1px solid var(--divider); border-radius: 12px; overflow-wrap: anywhere }
.up { display: inline-flex; align-items: center; gap: 8px; cursor: pointer }
.up input { position: absolute; width: 1px; height: 1px; opacity: 0 }
.up:focus-within { outline: 2px solid var(--accent) }
</style>
