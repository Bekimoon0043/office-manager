'use client';

import * as React from 'react';

// the first page is already on screen when the scripts arrive, so it does not move
let first = true;

/** A new page fades in and grows into place. It never waits: the page can be used while it moves. */
export function PageTransition({ children }: { children: React.ReactNode }) {
  const [move] = React.useState(() => !first);
  React.useEffect(() => { first = false; }, []);
  return <div className={move ? 'page-in' : undefined}>{children}</div>;
}
