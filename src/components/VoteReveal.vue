<script setup lang="ts">
import gsap from 'gsap'
import { onBeforeUnmount, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { confetti } from '@/lib/confetti'

const props = defineProps<{ title: string; yes: number; no: number; abstain: number; passed: boolean; resolution: boolean }>()
const emit = defineEmits<{ done: [] }>()
const { t } = useI18n()

const rows = [
  { key: 'yes', n: props.yes },
  { key: 'no', n: props.no },
  { key: 'abstain', n: props.abstain },
] as const
const max = Math.max(1, props.yes, props.no, props.abstain)

const root = ref<HTMLElement | null>(null)
let ctx: gsap.Context | null = null
let timer: ReturnType<typeof setTimeout>
const skip = () => emit('done')
const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') skip() }

onMounted(() => {
  // The overlay lets clicks through, so the next click both skips it and does its job.
  timer = setTimeout(() => document.addEventListener('pointerdown', skip), 0)
  document.addEventListener('keydown', onKey)
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) {
    if (props.resolution && props.passed) confetti()
    timer = setTimeout(skip, 2500)
    return
  }
  ctx = gsap.context(() => {
    const tl = gsap.timeline({ onComplete: skip })
    tl.from(root.value, { opacity: 0, duration: 0.15 })
      .from('.vr-bar i', { scaleX: 0, duration: 0.8, ease: 'power3.out', stagger: 0.08 })
      .from('.vr-n', { textContent: 0, snap: { textContent: 1 }, duration: 0.8, ease: 'power3.out', stagger: 0.08 }, '<')
      .from('.vr-stamp', { scale: 3, opacity: 0, rotation: -24, duration: 0.25, ease: 'power4.in' })
      .call(() => { if (props.resolution && props.passed) confetti() })
      .to(root.value, { opacity: 0, duration: 0.25 }, props.resolution && props.passed ? '+=2.4' : '+=1.4')
  }, root.value!)
})
onBeforeUnmount(() => {
  clearTimeout(timer)
  document.removeEventListener('pointerdown', skip)
  document.removeEventListener('keydown', onKey)
  ctx?.revert()
})
</script>

<template>
  <Teleport to="body">
    <div ref="root" class="vr" role="status">
      <h2>{{ title }}</h2>
      <div v-for="r in rows" :key="r.key" class="vr-row" :class="r.key">
        <span>{{ t('modes.' + r.key) }}</span>
        <span class="vr-bar"><i :style="{ width: `${(r.n / max) * 100}%` }" /></span>
        <b class="vr-n">{{ r.n }}</b>
      </div>
      <strong class="vr-stamp" :class="{ failed: !passed }">{{ t('modes.status.' + (passed ? 'passed' : 'failed')) }}</strong>
    </div>
  </Teleport>
</template>

<style scoped>
.vr { position: fixed; inset: 0; z-index: 150; display: grid; place-content: center; justify-items: center; gap: 18px; padding: 24px; pointer-events: none; background: rgb(18 14 12 / .94); color: #fbeee5 }
h2 { margin: 0; max-width: 80vw; text-align: center; font-family: var(--font-display); font-size: clamp(1.4rem, 3.4vw, 2.6rem) }
.vr-row { display: grid; grid-template-columns: 8ch 1fr 3ch; align-items: center; gap: 14px; width: min(760px, 86vw); font-size: clamp(1rem, 2vw, 1.5rem); font-weight: 700 }
.vr-bar { height: 28px; border-radius: 999px; background: rgb(255 255 255 / .1); overflow: hidden }
.vr-bar i { display: block; height: 100%; border-radius: inherit; background: #8a817c; transform-origin: left }
.yes .vr-bar i { background: #4c9a63 }
.no .vr-bar i { background: #c4483a }
.vr-n { font-variant-numeric: tabular-nums; text-align: right }
.vr-stamp { margin-top: 10px; padding: 6px 34px; border: 6px solid #6fc487; border-radius: 16px; color: #6fc487; rotate: -6deg; font-family: var(--font-display); font-size: clamp(2.4rem, 7vw, 5.5rem); text-transform: uppercase }
.vr-stamp.failed { border-color: #f0776a; color: #f0776a }
</style>
