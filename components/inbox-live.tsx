'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { browserClient } from '@/lib/supabase/client';

/**
 * Refreshes the current screen when a new inbox entry arrives for the signed-in person
 * (Supabase Realtime, filtered by row level security to their own rows). If Realtime is not
 * enabled on the project the page still works: counts refresh on navigation.
 */
export function InboxLive({ personId }: { personId: string }) {
  const router = useRouter();
  React.useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    let left = false;
    let leave = () => {};
    // after the page is usable: listening is never what the reader waits for
    const start = setTimeout(() => void browserClient().then((supabase) => {
      if (left) return;
      const channel = supabase
        .channel(`inbox:${personId}`)
        .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'inbox_items', filter: `recipient_id=eq.${personId}` }, () => {
          clearTimeout(timer);
          timer = setTimeout(() => router.refresh(), 400);
        })
        .subscribe();
      leave = () => void supabase.removeChannel(channel);
    }).catch(() => {}), 1500);
    return () => {
      left = true;
      clearTimeout(start);
      clearTimeout(timer);
      leave();
    };
  }, [personId, router]);
  return null;
}
