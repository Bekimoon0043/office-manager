/**
 * Runs before Next.js starts in the browser. On a slow connection the data of a page arrives in
 * pieces after its HTML. React then begins to connect the page while parts of that data are missing,
 * loses its place when it has to wait inside a long list, reports a hydration mismatch (React error
 * 418) and draws the whole page again. Here the pieces wait until the page has arrived completely.
 * The page can be read all that time, and no page of this platform sends its content later.
 * Checked with a slowed connection; without this file 15 of 25 loads of Home failed.
 */
type Piece = unknown[];
const w = window as unknown as { __next_f?: Piece[] };

if (document.readyState === 'loading') {
  const pieces: Piece[] = (w.__next_f = w.__next_f ?? []);
  const waiting = pieces.splice(0);
  let deliver = (p: Piece) => Array.prototype.push.call(pieces, p);
  let open = false;
  const push = (p: Piece) => (open ? deliver(p) : waiting.push(p));
  // Next.js puts its own receiver in place of push
  Object.defineProperty(pieces, 'push', { configurable: true, get: () => push, set: (f: typeof deliver) => { deliver = f; } });
  // registered before the listener of Next.js that ends the data, so everything is in before that
  document.addEventListener('DOMContentLoaded', () => { open = true; for (const p of waiting.splice(0)) deliver(p); });
}
