<script setup lang="ts">
// A committee's resolutions. The list is Confexon's event_outputs, so both apps
// show the same entries; only the file itself lives in the cmd-resolutions bucket.
import { Download, Upload } from 'lucide-vue-next'
import { onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { supabase } from '@/lib/supabase'

const props = defineProps<{ committeeId: string }>()
const { t, locale } = useI18n()
const BUCKET = 'cmd-resolutions'
const files = ref<{ id: number; title: string; url: string; created_at: string }[]>([])
const committee = ref<{ event_id: string; name: string } | null>(null)
const busy = ref(false)
const error = ref('')

// Storage keys only take plain characters.
const safe = (name: string) => name.replace(/ı/g, 'i').normalize('NFKD').replace(/[̀-ͯ]/g, '').replace(/[^\w.-]+/g, '_')

async function load() {
  if (!committee.value) {
    const { data, error: e } = await supabase.from('cmd_committees').select('event_id, name').eq('id', props.committeeId).single()
    if (e) { error.value = t('reso.loadFailed'); return }
    committee.value = data
  }
  const { data, error: e } = await supabase.from('event_outputs')
    .select('id, title, url, created_at')
    .eq('event_id', committee.value!.event_id)
    .eq('kind', 'resolution')
    .like('url', `%/${BUCKET}/${props.committeeId}/%`)
    .order('created_at', { ascending: false })
  if (e) { error.value = t('reso.loadFailed'); return }
  files.value = data
}
async function upload(ev: Event) {
  const input = ev.target as HTMLInputElement
  const file = input.files?.[0]
  if (!file || !committee.value) return
  busy.value = true
  error.value = ''
  const path = `${props.committeeId}/${Date.now()}-${safe(file.name)}`
  const store = supabase.storage.from(BUCKET)
  let { error: e }: { error: unknown } = await store.upload(path, file)
  if (!e) {
    ;({ error: e } = await supabase.from('event_outputs').insert({
      event_id: committee.value.event_id,
      kind: 'resolution',
      title: `${committee.value.name} — ${file.name.replace(/\.[^.]+$/, '')}`.slice(0, 200),
      url: store.getPublicUrl(path).data.publicUrl,
    }))
  }
  busy.value = false
  input.value = ''
  if (e) error.value = t('reso.uploadFailed')
  else await load()
}
onMounted(load)
</script>

<template>
  <div class="rf">
    <ul v-if="files.length">
      <li v-for="f in files" :key="f.id">
        <span>{{ f.title }} <small class="muted">{{ new Date(f.created_at).toLocaleString(locale) }}</small></span>
        <a class="lang" :href="`${f.url}?download=`" rel="noopener"><Download :size="16" /> {{ t('reso.download') }}</a>
      </li>
    </ul>
    <p v-else-if="!error" class="muted">{{ t('reso.none') }}</p>
    <label class="lang up">
      <Upload :size="16" /> {{ busy ? t('reso.uploading') : t('reso.upload') }}
      <input type="file" accept=".pdf,.doc,.docx" :disabled="busy || !committee" @change="upload" />
    </label>
    <small class="muted">{{ t('reso.public') }}</small>
    <p v-if="error" class="err" role="alert">{{ error }}</p>
  </div>
</template>

<style scoped>
.rf { display: grid; gap: 10px; justify-items: start; margin-bottom: 18px }
ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 6px; width: 100% }
li { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 8px 12px; background: var(--white); border: 1px solid var(--divider); border-radius: 8px; overflow-wrap: anywhere }
li a, .up { display: inline-flex; align-items: center; gap: 8px; text-decoration: none }
.up { cursor: pointer }
.up input { position: absolute; width: 1px; height: 1px; opacity: 0 }
.up:focus-within { outline: 2px solid var(--accent) }
</style>
