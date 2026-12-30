/**
 * A page of this platform to continue to, or the start page. Read as a browser reads it: "/\evil.com" and
 * "/<tab>/evil.com" both leave the site, so looking only at the first characters is not enough.
 */
export function safePath(v: unknown): string {
  if (typeof v !== 'string' || !v.startsWith('/')) return '/';
  try {
    const here = 'https://here.invalid', u = new URL(v, here);
    if (u.origin !== here || /^\/(login|auth)(\/|$)/.test(u.pathname) || u.pathname.startsWith('//')) return '/';
    return u.pathname + u.search + u.hash;
  } catch { return '/'; }
}
