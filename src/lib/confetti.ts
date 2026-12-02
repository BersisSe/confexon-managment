import gsap from 'gsap'

const COLORS = ['#f2a272', '#bd6b39', '#3e7c4f', '#4a6fa5', '#e8c547', '#fbeee5']

// A short burst from the two bottom corners. Never blocks clicks.
export function confetti() {
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return
  const layer = document.body.appendChild(document.createElement('div'))
  layer.setAttribute('aria-hidden', 'true')
  layer.style.cssText = 'position:fixed;inset:0;z-index:200;pointer-events:none;overflow:hidden'
  const tl = gsap.timeline({ onComplete: () => layer.remove() })
  for (let i = 0; i < 160; i++) {
    const side = i % 2 ? 1 : -1
    const el = layer.appendChild(document.createElement('i'))
    el.style.cssText = `position:absolute;width:9px;height:14px;background:${COLORS[i % COLORS.length]}`
    gsap.set(el, { x: side < 0 ? 0 : innerWidth, y: innerHeight })
    const x = innerWidth / 2 + side * gsap.utils.random(-0.15, 0.5) * innerWidth
    const peak = innerHeight * gsap.utils.random(0.05, 0.55)
    const delay = gsap.utils.random(0, 0.2)
    tl.to(el, { x, duration: 2.6, ease: 'power2.out' }, delay)
      .to(el, { y: peak, duration: 0.8, ease: 'power3.out' }, delay)
      .to(el, { y: innerHeight + 30, duration: 1.8, ease: 'power1.in' }, delay + 0.8)
      .to(el, { rotation: gsap.utils.random(-720, 720), rotationX: gsap.utils.random(-900, 900), duration: 2.6 }, delay)
  }
}
