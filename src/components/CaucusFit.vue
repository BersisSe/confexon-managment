<script setup lang="ts">
// How many speeches fit in a moderated caucus, filling up as countries are
// listed. Going over or an uneven split only warns: procedures differ.
import { TriangleAlert } from 'lucide-vue-next'
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'

const props = defineProps<{ total: number; each: number; listed?: number; timeLeft?: number }>()
const { t } = useI18n()
const valid = computed(() => props.total > 0 && props.each > 0)
// Full speeches in the time still unused; the split is judged on the whole total.
const fit = computed(() => Math.floor((props.timeLeft ?? props.total) / props.each))
// Less than one full speech left, but a shorter one can still be given.
const short = computed(() => live.value && !fit.value && !props.listed && !!props.timeLeft)
const over = computed(() => props.total % props.each)
const live = computed(() => props.listed !== undefined)
const extra = computed(() => (props.listed ?? 0) - fit.value)
const share = computed(() => (fit.value ? Math.min(1, (props.listed ?? 0) / fit.value) : 1))
</script>

<template>
  <div v-if="valid" class="fit" :class="{ full: live && extra === 0, over: live && extra > 0 }" role="status">
    <!-- A new key replays the bump whenever the number changes. -->
    <strong :key="live ? listed : fit" class="num">{{ live ? listed : fit }}<small v-if="live"> / {{ fit }}</small></strong>
    <div class="info">
      <span class="what">{{ t(live ? 'modes.listed' : 'modes.fits') }}</span>
      <span v-if="live" class="state">{{ short ? t('modes.shortLeft', { s: timeLeft }) : extra > 0 ? t('modes.overTime', { n: extra }) : extra === 0 ? t('modes.listFull') : t('modes.moreFit', { n: -extra }) }}</span>
      <span v-if="live" class="bar" aria-hidden="true"><i :style="{ transform: `scaleX(${share})` }" /></span>
    </div>
    <p v-if="over" class="uneven"><TriangleAlert :size="18" aria-hidden="true" />{{ t('modes.uneven', { left: over }) }}</p>
  </div>
</template>

<style scoped>
.fit { display: flex; flex-wrap: wrap; align-items: center; gap: 10px 16px; padding: 12px 16px; border: 1px solid var(--accent); border-radius: var(--radius); background: var(--accent-soft) }
.num { font-family: var(--font-display); font-size: 2.6rem; line-height: 1; font-variant-numeric: tabular-nums; animation: bump .3s var(--ease-out) }
.num small { font-size: .55em; color: var(--text-muted) }
@keyframes bump { 40% { scale: 1.18 } }
.info { flex: 1 1 180px; display: grid; gap: 2px }
.what { font-weight: 700; font-size: 1.05rem }
.state { font-size: 14px; font-weight: 600; color: var(--text-muted) }
.bar { height: 8px; margin-top: 4px; border-radius: 999px; background: var(--cream-deep); overflow: hidden }
.bar i { display: block; height: 100%; background: var(--accent); transform-origin: left; transition: transform .25s var(--ease-out) }
.full { border-color: var(--success-line); background: var(--success-soft) }
.full .bar i { background: var(--success) }
.over { border-color: var(--warn-line); background: var(--warn-soft) }
.over .bar i { background: #d99a2b }
.over .state { color: var(--warn-text) }
.uneven { flex-basis: 100%; display: flex; align-items: center; gap: 8px; margin: 0; padding: 8px 12px; border: 1px solid var(--warn-line); border-radius: var(--radius); background: var(--warn-soft); color: var(--warn-text); font-size: 14px; font-weight: 600 }
.uneven svg { flex: none }
</style>
