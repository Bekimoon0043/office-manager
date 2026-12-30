/**
 * What a page may load. Scripts run only with the one-time mark of this answer, so a text that somebody
 * managed to store as markup stays dead. Files come from the storage of the project, over signed links.
 */
export function contentPolicy(nonce: string, supabase: string | undefined, dev: boolean): string {
  const api = supabase ? new URL(supabase).origin : '', live = api.replace(/^http/, 'ws'), secure = api.startsWith('https:');
  return [
    "default-src 'self'",
    `script-src 'self' 'nonce-${nonce}' 'strict-dynamic'${dev ? " 'unsafe-eval'" : ''}`,
    // styles written on an element (sizes of bars, places of menus) cannot carry a mark
    "style-src 'self' 'unsafe-inline'",
    `img-src 'self' data: blob: ${api}`.trimEnd(),
    "font-src 'self' data:",
    `connect-src 'self' ${api} ${live}`.trimEnd(),
    `frame-src ${api || "'none'"}`,
    `media-src ${api || "'none'"}`,
    "worker-src 'self'", "manifest-src 'self'", "object-src 'none'", "base-uri 'none'", "form-action 'self'", "frame-ancestors 'none'",
    ...(secure ? ['upgrade-insecure-requests'] : []),
  ].join('; ');
}
