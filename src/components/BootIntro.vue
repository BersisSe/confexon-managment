<script setup lang="ts">
// Opening animation: once per browser tab, about a second, never in the way.
import gsap from 'gsap'
import { onBeforeUnmount, onMounted, ref } from 'vue'

const KEY = 'cmd-intro-seen'
function seen() {
  try { return sessionStorage.getItem(KEY) === '1' } catch { return false }
}
// The chair console is projected: reloading it must never play anything.
const show = ref(!seen() && !location.pathname.endsWith('/session') && !matchMedia('(prefers-reduced-motion: reduce)').matches)

const root = ref<HTMLElement | null>(null)
let ctx: gsap.Context | null = null
let fallback: ReturnType<typeof setTimeout>
const skip = () => { show.value = false; stop() }
function stop() {
  clearTimeout(fallback)
  ctx?.revert()
  ctx = null
  document.removeEventListener('pointerdown', skip)
  document.removeEventListener('keydown', skip)
}

onMounted(() => {
  try { sessionStorage.setItem(KEY, '1') } catch { /* storage unavailable */ }
  if (!show.value) return
  // A throttled tab can stall the timeline; never leave the cover up.
  fallback = setTimeout(skip, 2500)
  // The overlay lets input through, so a click or key both skips and does its job.
  document.addEventListener('pointerdown', skip)
  document.addEventListener('keydown', skip)
  ctx = gsap.context(() => {
    gsap.timeline({ onComplete: skip })
      .from('.bi-logo', { scale: 0.4, rotation: -200, opacity: 0, duration: 0.6, ease: 'back.out(1.7)' })
      .from('.bi-name span', { yPercent: 110, duration: 0.35, ease: 'power3.out', stagger: 0.035 }, '-=0.25')
      .to('.bi-mark', { y: -24, opacity: 0, duration: 0.25, ease: 'power2.in' }, '+=0.25')
      .to(root.value, { yPercent: -100, duration: 0.4, ease: 'power3.inOut' }, '-=0.1')
  }, root.value!)
})
onBeforeUnmount(stop)
</script>

<template>
  <div v-if="show" ref="root" class="bi" aria-hidden="true">
    <div class="bi-mark">
      <img class="bi-logo" src="/logo.png" alt="" width="104" height="104" />
      <div class="bi-name"><span v-for="(c, i) in 'Commander'" :key="i">{{ c }}</span></div>
    </div>
  </div>
</template>

<style scoped>
.bi { position: fixed; inset: 0; z-index: 300; display: grid; place-content: center; pointer-events: none; background: #161210; color: #fbeee5 }
.bi-mark { display: grid; justify-items: center; gap: 14px }
.bi-name { display: flex; overflow: hidden; font-family: var(--font-display); font-weight: 700; font-size: clamp(2rem, 6vw, 3.4rem); line-height: 1.15 }
.bi-name span { display: inline-block }
</style>
