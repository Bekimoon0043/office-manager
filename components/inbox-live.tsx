'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { browserClient } from '@/lib/supabase/client';

const EVERY = 60_000;

/** Refreshes the current screen when a new inbox entry arrived. It asks once a minute, and only while the page is looked at. */
export function InboxLive({ personId }: { personId: string }) {
  const router = useRouter();
  React.useEffect(() => {
    let left = false;
    let known: string | null | undefined;
    const ask = async () => {
      if (document.hidden) return;
      try {
        const supabase = await browserClient();
        const { data, error } = await supabase.from('inbox_items').select('id').eq('recipient_id', personId).order('created_at', { ascending: false }).limit(1);
        if (left || error) return;
        const newest = (data[0]?.id as string | undefined) ?? null;
        if (known !== undefined && newest !== known) router.refresh();
        known = newest;
      } catch { /* the next round asks again */ }
    };
    // after the page is usable: listening is never what the reader waits for
    const start = setTimeout(ask, 1500), round = setInterval(ask, EVERY);
    document.addEventListener('visibilitychange', ask);
    return () => { left = true; clearTimeout(start); clearInterval(round); document.removeEventListener('visibilitychange', ask); };
  }, [personId, router]);
  return null;
}
