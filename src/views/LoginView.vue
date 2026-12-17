<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import { useAuth } from '@/stores/auth'
import { phone } from '@/lib/device'
import { renderTurnstile, resetTurnstile, turnstileEnabled } from '@/lib/turnstile'

const { t } = useI18n()
const auth = useAuth()
const router = useRouter()
const email = ref('')
const password = ref('')
const error = ref('')
const busy = ref(false)
const widgetEl = ref<HTMLElement | null>(null)
let widgetId = ''
let token = ''

onMounted(async () => {
  if (!turnstileEnabled || !widgetEl.value) return
  try {
    widgetId = await renderTurnstile(widgetEl.value, {
      onToken: (v) => (token = v),
      onReset: () => (token = ''),
    })
  } catch {
    error.value = t('login.captchaLoad')
  }
})
onBeforeUnmount(() => window.turnstile?.remove(widgetId))

async function submit() {
  if (turnstileEnabled && !token) {
    error.value = t('login.captchaWait')
    return
  }
  busy.value = true
  error.value = ''
  const { error: e } = await auth.signIn(email.value, password.value, token)
  if (e) {
    error.value = e === 'captcha' ? t('login.captchaFailed') : t('login.failed')
    token = ''
    if (widgetId) resetTurnstile(widgetId)
  } else {
    await router.replace({ name: 'committees' })
  }
  busy.value = false
}
</script>

<template>
  <section class="login">
    <div class="intro">
      <h1>{{ t('login.headline') }}</h1>
      <i18n-t keypath="login.lead" tag="p" class="muted">
        <template #brand><span class="lead-brand">Confexon</span></template>
        <template #session><span class="underline">{{ t('login.session') }}<svg viewBox="0 0 100 12" preserveAspectRatio="none" aria-hidden="true"><path d="M2 8 C 25 3, 65 2, 98 6" pathLength="1" /></svg></span></template>
      </i18n-t>
      <div class="signature">
        <img src="/logo.png" alt="" width="60" height="60" />
        <p>
          <small>{{ t('login.signature') }}</small>
          <span class="wordmark"><b>Confexon</b> <span class="commander">Commander</span></span>
        </p>
      </div>
    </div>

    <form class="panel" @submit.prevent="submit">
      <h2>{{ t('login.title') }}</h2>
      <button type="button" class="google" @click="auth.signInGoogle()">
        <svg width="18" height="18" viewBox="0 0 48 48" aria-hidden="true"><path fill="#EA4335" d="M24 9.5c3.5 0 6.6 1.2 9.1 3.6l6.8-6.8C35.8 2.4 30.3 0 24 0 14.6 0 6.5 5.4 2.6 13.2l7.9 6.1C12.4 13.6 17.7 9.5 24 9.5z"/><path fill="#4285F4" d="M46.5 24.5c0-1.6-.1-3.1-.4-4.5H24v9h12.7c-.6 3-2.3 5.5-4.8 7.2l7.6 5.9c4.4-4.1 7-10.1 7-17.6z"/><path fill="#FBBC05" d="M10.5 28.7A14.5 14.5 0 0 1 9.5 24c0-1.6.3-3.2.8-4.7l-7.9-6.1A24 24 0 0 0 0 24c0 3.9.9 7.5 2.6 10.8l7.9-6.1z"/><path fill="#34A853" d="M24 48c6.5 0 11.9-2.1 15.9-5.8l-7.6-5.9c-2.1 1.4-4.9 2.3-8.3 2.3-6.3 0-11.6-4.1-13.5-9.8l-7.9 6.1C6.5 42.6 14.6 48 24 48z"/></svg>
        {{ t('login.google') }}
      </button>
      <div class="or"><span>{{ t('login.or') }}</span></div>
      <label>{{ t('login.email') }}<input v-model="email" type="email" autocomplete="username" required /></label>
      <label>{{ t('login.password') }}<input v-model="password" type="password" autocomplete="current-password" required /></label>
      <div ref="widgetEl" />
      <p v-if="error" class="err" role="alert">{{ error }}</p>
      <button class="btn" :disabled="busy">{{ t('login.submit') }}</button>
      <RouterLink v-if="!phone" :to="{ name: 'demo' }" class="demo">{{ t('demo.try') }}</RouterLink>
    </form>
  </section>
</template>

<style scoped>
.login { display: grid; grid-template-columns: 1fr 380px; gap: 64px; align-items: center; padding: 6vh 0 10vh }
.intro h1 { font-size: clamp(2.2rem, 5vw, 3.6rem); line-height: 1.05; margin: 0 0 14px }
.intro .muted { font-size: clamp(1.6rem, 3vw, 2.1rem); line-height: 1.3; max-width: 26ch }
.lead-brand { color: #e8710a; font-family: 'Bricolage Grotesque', var(--font-display); font-weight: 700 }
.panel { background: var(--surface-glass); border: 1px solid var(--divider); border-radius: 10px; padding: 32px; box-shadow: var(--shadow-lg); max-width: none }
.google { display: flex; align-items: center; justify-content: center; gap: 10px; min-height: 48px; border: 1px solid var(--divider); background: var(--white); border-radius: var(--radius); font: inherit; font-weight: 700; cursor: pointer; transition: box-shadow var(--dur-fast) ease }
.google:hover { box-shadow: var(--shadow-md) }
.or { display: flex; align-items: center; gap: 12px; color: var(--text-tertiary); font-size: 14px }
.or::before, .or::after { content: ''; flex: 1; height: 1px; background: var(--divider) }
.panel h2 { margin: 0 0 4px; font-size: 1.5rem }
.panel .btn { width: 100% }
.demo { text-align: center; font-weight: 700 }
.underline { position: relative; white-space: nowrap; color: var(--text); font-weight: 700 }
.underline svg { position: absolute; left: 0; bottom: -0.24em; width: 100%; height: 0.4em; overflow: visible }
.underline path { fill: none; stroke: #e8710a; stroke-width: 3.5; stroke-linecap: round; stroke-dasharray: 1 2; animation: draw 0.5s ease-out 0.4s both }
@keyframes draw { from { stroke-dashoffset: 1; opacity: 0 } 1% { opacity: 1 } }
@media (prefers-reduced-motion: reduce) { .underline path { animation: none } }
@media (prefers-reduced-motion: reduce) { .signature img, .wordmark, .commander { animation: none } }
.signature { display: flex; align-items: center; gap: 16px; margin-top: 40px; padding-top: 28px; border-top: 1px solid var(--divider); font-family: 'Bricolage Grotesque', var(--font-display) }
.signature img { animation: spin 0.7s cubic-bezier(.2,.8,.2,1) 0.3s both }
.signature p { margin: 0; display: grid; line-height: 1.15 }
.signature small { font-size: 1rem; color: var(--text-tertiary) }
.wordmark { font-size: clamp(1.6rem, 3vw, 2.2rem); font-weight: 700; animation: reveal 0.6s ease-out 0.7s both }
.wordmark b { color: #e8710a }
/* --accent-dark is light blue on the dark theme and navy on the light one */
.commander { color: var(--accent-dark); animation: blue 0.8s ease-out 1.3s both }
@keyframes blue { from { color: var(--text) } }
@keyframes spin { from { transform: rotate(-180deg) scale(.6); opacity: 0 } }
@keyframes reveal { from { clip-path: inset(0 100% 0 0) } to { clip-path: inset(0) } }
input:focus { outline: none; border-color: var(--accent); box-shadow: var(--ring) }
@media (max-width: 820px) { .login { grid-template-columns: 1fr; gap: 32px } }
</style>
