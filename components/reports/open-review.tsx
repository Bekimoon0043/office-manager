'use client';

import * as React from 'react';
import { runCommand } from '@/lib/actions';

/** Records that the employee opened the review. Opening is not receipt and not agreement. */
export function OpenReview({ id }: { id: string }) {
  const sent = React.useRef(false);
  React.useEffect(() => { if (!sent.current) { sent.current = true; void runCommand('review.open', { review_id: id }, crypto.randomUUID()); } }, [id]);
  return null;
}
