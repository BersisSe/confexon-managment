<script setup lang="ts">
import { computed, reactive } from 'vue'
import { flagUrl } from '@/lib/countryCode'
import { useSeatFlags } from '@/lib/flags'

const props = defineProps<{ name: string | null | undefined }>()
const flags = useSeatFlags()
const own = computed(() => (props.name ? flags.value[props.name] : undefined))
// URLs that did not load, so the next choice is tried instead.
const failed = reactive(new Set<string>())
const src = computed(() => props.name ? [own.value, flagUrl(props.name)].find((u) => u && !failed.has(u)) : null)
</script>

<template>
  <!-- Decorative: the country name is always next to it. -->
  <img v-if="src" class="flag" :class="{ own: src === own }" :src="src" alt="" width="64" height="64" @error="failed.add(src)" />
</template>

<style scoped>
.flag { display: inline-block; width: 1.5em; height: 1.5em; margin-right: .3em; vertical-align: -.4em; object-fit: contain }
/* A picture from the committee file can be any shape: never crop it, even where
   the screens crop the square country flags. */
img.flag.own { object-fit: contain }
</style>
