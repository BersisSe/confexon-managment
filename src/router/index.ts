import { createRouter, createWebHistory } from 'vue-router'
import { useAuth } from '@/stores/auth'
import { phone } from '@/lib/device'

const router = createRouter({
  history: createWebHistory(import.meta.env.BASE_URL),
  routes: [
    { path: '/login', name: 'login', component: () => import('@/views/LoginView.vue') },
    // Practice console with sample data; needs no account.
    { path: '/demo', name: 'demo', component: () => import('@/views/SessionView.vue') },
    // A self-made committee: stored in this browser, never sent to the server.
    { path: '/local/:id', name: 'local', component: () => import('@/views/SessionView.vue'), meta: { auth: true } },
    { path: '/', name: 'committees', component: () => import('@/views/CommitteesView.vue'), meta: { auth: true } },
    { path: '/management', name: 'management', component: () => import('@/views/ManagementView.vue'), meta: { auth: true } },
    { path: '/awards', name: 'awards', component: () => import('@/views/AwardsView.vue'), meta: { auth: true } },
    { path: '/resolutions', name: 'resolutions', component: () => import('@/views/ResolutionsView.vue'), meta: { auth: true } },
    { path: '/committee/:id/session', name: 'session', component: () => import('@/views/SessionView.vue'), meta: { auth: true } },
    // Rapporteur page is switched off until it gets a rework; old links land on the roster.
    { path: '/committee/:id/rapporteur', redirect: (to) => ({ name: 'roster', params: { id: to.params.id } }) },
    { path: '/committee/:id', name: 'roster', component: () => import('@/views/RosterView.vue'), meta: { auth: true } },
  ],
})

router.beforeEach(async (to) => {
  const auth = useAuth()
  if (!auth.ready) await auth.init()
  if (to.meta.auth && !auth.session) return { name: 'login' }
  if (to.name === 'login' && auth.session) return { name: 'committees' }
  // Phones start on management, the one screen that works there.
  if (phone && to.name === 'committees' && auth.session) return { name: 'management' }
})

export default router
