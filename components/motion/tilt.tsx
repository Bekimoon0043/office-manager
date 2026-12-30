'use client';

import * as React from 'react';
import { cn } from '@/lib/utils';

/**
 * A surface that leans toward the pointer, with real depth: children marked `tilt-lift` stand out from it.
 * Only for a mouse, and not with "reduce motion". The angle is written straight to the element, so nothing renders again.
 */
export function Tilt({ children, className, max = 5, as: Tag = 'div', flat, style }: { children: React.ReactNode; className?: string; /** degrees at the edge */ max?: number; as?: 'div' | 'section' | 'header'; /** the surface stays still and only what is inside it turns */ flat?: boolean; style?: React.CSSProperties }) {
  const ref = React.useRef<HTMLElement | null>(null);
  function move(e: React.PointerEvent) {
    const el = ref.current;
    if (!el || e.pointerType !== 'mouse') return;
    const box = el.getBoundingClientRect(), x = (e.clientX - box.left) / box.width - 0.5, y = (e.clientY - box.top) / box.height - 0.5;
    el.style.setProperty('--rx', `${(-y * 2 * max).toFixed(2)}deg`);
    el.style.setProperty('--ry', `${(x * 2 * max).toFixed(2)}deg`);
    el.style.setProperty('--mx', `${((x + 0.5) * 100).toFixed(1)}%`);
    el.style.setProperty('--my', `${((y + 0.5) * 100).toFixed(1)}%`);
  }
  function rest() { for (const k of ['--rx', '--ry']) ref.current?.style.removeProperty(k); }
  return <Tag ref={ref as React.Ref<HTMLDivElement>} onPointerMove={move} onPointerLeave={rest} className={cn(flat ? '' : 'tilt', className)} style={style}>{children}</Tag>;
}
