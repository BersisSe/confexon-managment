<script setup lang="ts">
// Every committee's resolutions in one place, for the event's admins.
import { onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { supabase } from '@/lib/supabase'
import LoadingScreen from '@/components/LoadingScreen.vue'
import ResolutionFiles from '@/components/ResolutionFiles.vue'

interface Committee { id: string; name: string; events: { title: string } | null }
const { t } = useI18n()
const committees = ref<Committee[]>([])
const loading = ref(true)
const failed = ref(false)

onMounted(async () => {
  // Row-level security limits this to committees the user may manage.
  const { data, error } = await supabase.from('cmd_committees').select('id, name, events(title)').order('sort_order')
  failed.value = !!error
  committees.value = (data ?? []) as unknown as Committee[]
  loading.value = false
})
</script>

<template>
  <section>
    <h1>{{ t('reso.title') }}</h1>
    <LoadingScreen v-if="loading" />
    <p v-else-if="failed" class="err" role="alert">{{ t('reso.loadFailed') }}</p>
    <template v-for="c in committees" v-else :key="c.id">
      <h2>{{ c.name }} <small class="muted">{{ c.events?.title }}</small></h2>
      <ResolutionFiles :committee-id="c.id" />
    </template>
  </section>
</template>
