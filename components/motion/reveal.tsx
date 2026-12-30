'use client';

import * as React from 'react';

/**
 * Pictures below the first screen play their entrance when they are reached, once. Until then they stand
 * finished, so nothing is ever hidden: without JavaScript, in print and for a search in the page.
 */
export function Reveal({ children, className }: { children: React.ReactNode; className?: string }) {
  const ref = React.useRef<HTMLDivElement>(null);
  React.useEffect(() => {
    const el = ref.current;
    if (!el || !('IntersectionObserver' in window) || el.getBoundingClientRect().top < window.innerHeight * 0.9) return;
    el.dataset.wait = '';
    const seen = new IntersectionObserver(([e]) => { if (e.isIntersecting) { delete el.dataset.wait; seen.disconnect(); } }, { threshold: 0.25 });
    seen.observe(el);
    return () => { delete el.dataset.wait; seen.disconnect(); };
  }, []);
  return <div ref={ref} className={className}>{children}</div>;
}
