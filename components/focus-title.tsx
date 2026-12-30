'use client';

import * as React from 'react';
import { usePathname } from 'next/navigation';

/**
 * After a navigation that removed the pressed link or button, the keyboard and the screen reader go
 * on at the title of the new page. When the focus is still on something, it stays there.
 */
export function FocusTitle() {
  const path = usePathname();
  const last = React.useRef(path);
  React.useEffect(() => {
    if (last.current === path) return;
    last.current = path;
    // after a closing dialog has given its focus back; a redirected page may take a moment longer to bring its title
    let left = 40;
    const t = setInterval(() => {
      const title = document.querySelector<HTMLElement>('#content h1');
      if (!title && --left > 0) return;
      clearInterval(t);
      if (document.activeElement && document.activeElement !== document.body) return;
      const to = title ?? document.getElementById('content');
      if (!to) return;
      to.tabIndex = -1;
      to.focus({ preventScroll: true });
    }, 60);
    return () => clearInterval(t);
  }, [path]);
  return null;
}
