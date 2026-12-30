'use client';

import * as React from 'react';
import { LazyMotion, MotionConfig, useReducedMotion } from 'motion/react';

const Ready = React.createContext(false);
/** False until the motion code has arrived. Until then things simply appear and disappear. */
export const useMotionReady = () => React.useContext(Ready);

/** The one spring of the interface. It settles in about 0.3 s. */
export const SPRING = { type: 'spring', stiffness: 520, damping: 40, mass: 0.9 } as const;

export function MotionProvider({ children }: { children: React.ReactNode }) {
  const [ready, setReady] = React.useState(false);
  // "reduce motion" on the device: the library would still fade and change heights, so nothing takes time at all
  const still = useReducedMotion();
  const load = React.useCallback(async () => {
    const f = (await import('./features')).default;
    setReady(true);
    return f;
  }, []);
  return (
    <LazyMotion features={load} strict>
      <MotionConfig reducedMotion="user" transition={still ? { duration: 0 } : SPRING}>
        <Ready value={ready}>{children}</Ready>
      </MotionConfig>
    </LazyMotion>
  );
}
