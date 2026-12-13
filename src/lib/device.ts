// The console needs room: phones only get login and management. Tablets are fine.
export const phone = matchMedia('(pointer: coarse)').matches && Math.min(screen.width, screen.height) < 600
