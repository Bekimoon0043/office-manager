'use client';

import * as React from 'react';
import { AnimatePresence, useReducedMotion } from 'motion/react';
import * as m from 'motion/react-m';
import { useMotionReady } from './provider';
import { cn } from '@/lib/utils';

/**
 * Rows that can be settled. When a refresh no longer brings a row it folds away and the rest close
 * up; a new row opens its place. Every child needs a key that belongs to its record.
 */
export function SettledList({ children, className }: { children: React.ReactNode; className?: string }) {
  const ready = useMotionReady(), still = useReducedMotion();
  return (
    <div className={cn('settled', className)}>
      <AnimatePresence initial={false}>
        {React.Children.toArray(children).map((child) => (
          <m.div
            key={React.isValidElement(child) ? child.key : String(child)} className="enter-row"
            initial={ready && !still ? { height: 0, opacity: 0, overflow: 'hidden' } : false} animate={{ height: 'auto', opacity: 1, transitionEnd: { overflow: 'visible' } }}
            exit={{ height: 0, opacity: 0, overflow: 'hidden', transition: still ? { duration: 0 } : { duration: 0.24, ease: [0.4, 0, 0.2, 1] } }}
          >
            {child}
          </m.div>
        ))}
      </AnimatePresence>
    </div>
  );
}
