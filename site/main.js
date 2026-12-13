// Progressive enhancement only: without this script every section is visible and still.
(() => {
  const reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches

  // Hero dot field, scaled in once with a short stagger (the source's "dotIn", 420ms).
  const dots = document.querySelector('.dots')
  if (dots) {
    const accents = new Set([17, 46, 47, 75, 104])
    for (let i = 0; i < 98; i++) {
      const d = document.createElement('i')
      const o = 0.08 + ((i * 37) % 11) / 40
      d.style.setProperty('--n', String(i))
      d.style.setProperty('--o', accents.has(i) ? '0.9' : o.toFixed(2))
      if (accents.has(i)) d.className = 'hi'
      dots.appendChild(d)
    }
  }

  // The inline script in <head> sets .motion before first paint, so nothing flashes.
  if (reduce || !('IntersectionObserver' in window)) return
  requestAnimationFrame(() => dots && dots.classList.add('on'))

  const io = new IntersectionObserver((entries) => {
    for (const e of entries) {
      if (!e.isIntersecting) continue
      e.target.classList.add('in')
      io.unobserve(e.target)
    }
  }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 })
  document.querySelectorAll('.reveal').forEach((el) => io.observe(el))
})()
