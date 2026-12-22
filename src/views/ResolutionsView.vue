<script setup lang="ts">
// Every committee's resolutions in one place, for the event's admins.
import { ExternalLink } from 'lucide-vue-next'
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { supabase } from '@/lib/supabase'
import { archivedEventIds } from '@/lib/archive'
import LoadingScreen from '@/components/LoadingScreen.vue'
import ResolutionFiles from '@/components/ResolutionFiles.vue'

interface Committee { id: string; name: string; event_id: string; events: { title: string } | null }
interface Output { id: number; event_id: string; title: string; url: string }
const { t } = useI18n()
const committees = ref<Committee[]>([])
const outputs = ref<Output[]>([])
const archived = ref(new Set<string>())
const loading = ref(true)
const failed = ref(false)

// Links added in Confexon belong to the conference, not to a committee here.
const groups = computed(() => [false, true].map((old) => {
  const here = (id: string) => archived.value.has(id) === old
  return {
    old,
    committees: committees.value.filter((c) => here(c.event_id)),
    other: outputs.value.filter((o) => here(o.event_id) && !o.url.includes('/cmd-resolutions/')),
  }
}).filter((g) => g.committees.length || g.other.length))

onMounted(async () => {
  // Row-level security limits this to committees the user may manage.
  const { data, error } = await supabase.from('cmd_committees').select('id, name, event_id, events(title)').order('sort_order')
  committees.value = (data ?? []) as unknown as Committee[]
  archived.value = await archivedEventIds()
  const shared = await supabase.from('event_outputs').select('id, event_id, title, url')
    .in('event_id', [...new Set(committees.value.map((c) => c.event_id))])
    .eq('kind', 'resolution')
    .order('created_at', { ascending: false })
  outputs.value = shared.data ?? []
  failed.value = !!error || !!shared.error
  loading.value = false
})
</script>

<template>
  <section>
    <h1>{{ t('reso.title') }}</h1>
    <LoadingScreen v-if="loading" />
    <p v-else-if="failed" class="err" role="alert">{{ t('reso.loadFailed') }}</p>
    <template v-else>
      <component :is="g.old ? 'details' : 'div'" v-for="g in groups" :key="String(g.old)">
        <summary v-if="g.old">{{ t('reso.archived') }}</summary>
        <template v-for="c in g.committees" :key="c.id">
          <h2>{{ c.name }} <small class="muted">{{ c.events?.title }}</small></h2>
          <ResolutionFiles :committee-id="c.id" />
        </template>
        <template v-if="g.other.length">
          <h2>{{ t('reso.other') }}</h2>
          <ul>
            <li v-for="o in g.other" :key="o.id">
              {{ o.title }}
              <a :href="o.url" target="_blank" rel="noopener"><ExternalLink :size="16" /> {{ t('reso.open') }}</a>
            </li>
          </ul>
        </template>
      </component>
    </template>
  </section>
</template>

<style scoped>
summary { cursor: pointer; font-weight: 700; color: var(--text-muted) }
</style>
