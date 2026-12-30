'use client';

import * as React from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import * as Dialog from '@radix-ui/react-dialog';
import { CornerDownLeft, FolderPlus, ListPlus, NotebookPen, Search, X, type LucideIcon } from 'lucide-react';
import { navGroups, type NavFlags } from '@/components/nav';
import { cn } from '@/lib/utils';

type Choice = { href: string; label: string; hint?: string; icon: LucideIcon };

/**
 * Search from anywhere: the field or Ctrl K opens a panel that jumps to a section or searches the
 * records. It is a shortcut. The field is a real link to the search page and works without it.
 */
export function SearchPanel({ flags, small }: { flags: NavFlags; small?: boolean }) {
  const router = useRouter();
  const id = React.useId();
  const [open, setOpen] = React.useState(false);
  const [text, setText] = React.useState('');
  const [at, setAt] = React.useState(0);

  // what had the focus gets it back when the panel closes; the opener is a link, not a dialog trigger
  const opener = React.useRef<HTMLElement | null>(null);
  const link = React.useRef<HTMLAnchorElement>(null);
  const left = React.useRef(false);
  const show = React.useCallback(() => {
    const now = document.activeElement;
    opener.current = now instanceof HTMLElement && now !== document.body ? now : link.current;
    left.current = false;
    setOpen(true);
  }, []);

  React.useEffect(() => {
    if (small) return;
    const press = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && !e.shiftKey && !e.altKey && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        if (!document.querySelector('[role="dialog"]')) show();
      }
    };
    window.addEventListener('keydown', press);
    return () => window.removeEventListener('keydown', press);
  }, [small, show]);

  const q = text.trim();
  const choices = React.useMemo<Choice[]>(() => {
    const all: Choice[] = [
      ...navGroups(flags).flatMap((g) => g.items.map((i) => ({ ...i, hint: g.label }))),
      { href: '/tasks/new', label: 'New task', hint: 'New', icon: ListPlus },
      { href: '/reports/log', label: 'Daily log', hint: 'New', icon: NotebookPen },
      { href: '/projects/new', label: 'Propose project', hint: 'New', icon: FolderPlus },
    ];
    if (!q) return all;
    const found = all.filter((c) => c.label.toLowerCase().includes(q.toLowerCase()));
    return [{ href: `/search?q=${encodeURIComponent(q)}`, label: `Search all records for “${q}”`, icon: Search }, ...found];
  }, [flags, q]);
  const cur = Math.min(at, choices.length - 1);

  function change(o: boolean) { setOpen(o); if (!o) { setText(''); setAt(0); } }
  function go(href: string) { left.current = true; change(false); router.push(href); }
  function key(e: React.KeyboardEvent) {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      const next = (cur + (e.key === 'ArrowDown' ? 1 : -1) + choices.length) % choices.length;
      setAt(next);
      document.getElementById(`${id}-${next}`)?.scrollIntoView({ block: 'nearest' });
    } else if (e.key === 'Enter') { e.preventDefault(); go(choices[cur].href); }
  }

  return (
    <Dialog.Root open={open} onOpenChange={change}>
      <Link
        ref={link} href="/search" aria-label={small ? 'Search' : undefined} aria-keyshortcuts={small ? undefined : 'Control+K'}
        onClick={(e) => { if (e.ctrlKey || e.metaKey || e.shiftKey) return; e.preventDefault(); show(); }}
        className={small ? 'tap inline-flex size-11 items-center justify-center' : 'tap flex w-full max-w-md items-center gap-2.5 rounded-full border border-control/70 bg-ground/70 px-4 text-sm text-muted transition-[border-color,box-shadow,background-color] duration-150 hover:border-control hover:bg-paper hover:shadow-card'}
      >
        <Search className={small ? 'size-5' : 'size-4'} aria-hidden="true" />
        {small ? null : <><span className="flex-1">Search or go to…</span><kbd className="rounded border border-rule bg-paper px-1.5 py-0.5 font-sans text-xs">Ctrl K</kbd></>}
      </Link>
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 z-40 bg-overlay data-[state=closed]:animate-fade-out data-[state=open]:animate-fade-in" />
        <Dialog.Content
          aria-describedby={undefined}
          onCloseAutoFocus={(e) => { e.preventDefault(); if (!left.current) (opener.current?.isConnected ? opener.current : link.current)?.focus(); }}
          className="fixed inset-x-2 top-2 z-50 flex max-h-[80dvh] flex-col overflow-hidden rounded-xl bg-raised shadow-panel data-[state=closed]:animate-dialog-out data-[state=open]:animate-dialog-in sm:inset-x-0 sm:top-[12dvh] sm:mx-auto sm:max-w-xl">
          <Dialog.Title className="sr-only">Search</Dialog.Title>
          <div className="flex items-center gap-2 border-b border-rule pr-1 pl-4">
            <Search className="size-5 shrink-0 text-muted" aria-hidden="true" />
            <input
              type="text" role="combobox" aria-expanded="true" aria-controls={`${id}-list`} aria-activedescendant={`${id}-${cur}`} aria-autocomplete="list"
              aria-label="Search records or go to a section" autoComplete="off" autoFocus value={text} placeholder="Name, reference or section"
              onChange={(e) => { setText(e.target.value); setAt(0); }} onKeyDown={key}
              className="min-h-14 min-w-0 flex-1 bg-transparent text-base text-ink outline-none placeholder:text-muted"
            />
            <Dialog.Close aria-label="Close" className="inline-flex size-11 shrink-0 items-center justify-center rounded-sm hover:bg-sunken"><X className="size-5" aria-hidden="true" /></Dialog.Close>
          </div>
          <ul id={`${id}-list`} role="listbox" aria-label="Results" className="min-h-0 flex-1 overflow-y-auto p-1.5">
            {choices.map((c, i) => (
              // the field keeps the focus and handles the keys (combobox pattern)
              <li
                key={c.href} id={`${id}-${i}`} role="option" aria-selected={i === cur} onClick={() => go(c.href)} onPointerMove={() => setAt(i)}
                className={cn('flex min-h-11 cursor-pointer items-center gap-3 rounded-sm px-3 text-sm', i === cur ? 'bg-brand-soft' : '')}
              >
                <c.icon className="size-4.5 shrink-0 text-muted" aria-hidden="true" />
                <span className="min-w-0 flex-1 truncate font-medium">{c.label}</span>
                {c.hint ? <span className="text-xs text-muted">{c.hint}</span> : null}
                {i === cur ? <CornerDownLeft className="size-3.5 text-muted" aria-hidden="true" /> : null}
              </li>
            ))}
          </ul>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
