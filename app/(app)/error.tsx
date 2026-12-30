'use client';

import { Button } from '@/components/ui/button';

export default function AppError({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  return (
    <div className="py-10">
      <h1 className="text-2xl">This page could not be loaded</h1>
      <p className="mt-2 max-w-xl text-muted">Nothing was changed. Try again. If it keeps failing, tell the platform operator what you were opening{error.digest ? ` and quote reference ${error.digest}` : ''}.</p>
      <div className="mt-5"><Button variant="primary" onClick={reset}>Try again</Button></div>
    </div>
  );
}
