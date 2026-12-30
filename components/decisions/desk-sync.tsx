'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';

/**
 * Keeps the selected request in the address. Without it a refresh after a decision would jump to
 * the next request before the result was seen. Small screens have no desk, so a shared address
 * opens the record there.
 */
export function DeskSync({ id, href, record, explicit, mine }: { id: string; href: string; /** where small screens open it */ record: string; explicit: boolean; mine: boolean }) {
  const router = useRouter();
  React.useEffect(() => {
    if (!window.matchMedia('(min-width: 64rem)').matches) {
      if (explicit) router.replace(record);
      return;
    }
    if (!explicit) window.history.replaceState(null, '', href);
    const row = document.querySelector<HTMLElement>('[data-queue] [aria-current]'), box = row?.closest<HTMLElement>('[data-queue]');
    if (!row || !box) return;
    const a = row.getBoundingClientRect(), b = box.getBoundingClientRect();
    if (a.bottom > b.bottom || a.top < b.top) box.scrollTop += a.top - b.top - 56;
  }, [id, href, record, explicit, router]);
  // the button that was pressed is gone with the decision: the keyboard goes on to the next request
  const was = React.useRef({ id, mine });
  React.useEffect(() => {
    const settled = was.current.id === id && was.current.mine && !mine;
    was.current = { id, mine };
    if (!settled) return;
    const t = setTimeout(() => { if (document.activeElement === document.body || !document.activeElement) document.querySelector<HTMLElement>('[data-next]')?.focus({ preventScroll: true }); }, 700);
    return () => clearTimeout(t);
  }, [id, mine]);
  return null;
}
