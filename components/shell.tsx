'use client';

import * as React from 'react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import * as Dropdown from '@radix-ui/react-dropdown-menu';
import { Check, ChevronDown, FilePlus2, FolderPlus, Inbox, ListPlus, LogOut, Menu, NotebookPen, PanelLeftClose, PanelLeftOpen, Plus, ShieldAlert, ShieldCheck } from 'lucide-react';
import { signOut } from '@/app/login/actions';
import { Emblem, Wordmark } from '@/components/brand';
import { isActive, navGroups, PRIMARY, type NavFlags, type NavItem } from '@/components/nav';
import { SearchPanel } from '@/components/search-panel';
import { remember, THEMES, useTheme, type Theme } from '@/components/theme-choice';
import { LinkPending } from '@/components/link-pending';
import { Marker } from '@/components/motion/marker';
import { Pop } from '@/components/motion/pop';
import * as m from 'motion/react-m';
import { buttonVariants } from '@/components/ui/button';
import { cn } from '@/lib/utils';

export type { NavFlags };

function Count({ n, className }: { n: number; className?: string }) {
  if (n <= 0) return null;
  return (
    <Pop n={n} className={cn('num min-w-5 rounded-full bg-chrome-gold px-1.5 text-center text-xs leading-5 font-semibold text-chrome', className)}>
      <span aria-hidden="true">{n > 99 ? '99+' : n}</span><span className="sr-only">, {n} unread</span>
    </Pop>
  );
}

/** Desktop: every section in five named groups. Icons only is a choice, remembered on this device. */
export function SideNav({ flags, startCollapsed }: { flags: NavFlags; startCollapsed: boolean }) {
  const path = usePathname();
  const [small, setSmall] = React.useState(startCollapsed);
  const Toggle = small ? PanelLeftOpen : PanelLeftClose;
  return (
    <nav aria-label="Main" className={cn('hidden shrink-0 border-r border-chrome-rule bg-chrome text-on-chrome [--focus:var(--chrome-gold)] lg:block print:hidden', small ? 'w-16' : 'w-60')}>
      <m.div layoutRoot className="sticky top-0 flex h-dvh flex-col">
        <Link href="/" aria-label="Luxurycon, home" className={cn('tap flex min-h-16 shrink-0 items-center gap-3 border-b border-chrome-rule', small ? 'justify-center' : 'px-4')}>
          <Emblem />{small ? null : <Wordmark />}
        </Link>
        <m.div layoutScroll className="min-h-0 flex-1 overflow-y-auto py-2 [scrollbar-color:var(--chrome-active)_transparent] [scrollbar-width:thin]">
          {navGroups(flags).map((g) => (
            <section key={g.label} aria-label={g.label} className={cn('py-1.5', small ? 'border-b border-chrome-rule last:border-b-0' : '')}>
              {small ? null : <p className="px-4 pt-1.5 pb-1 text-xs font-medium text-chrome-muted" aria-hidden="true">{g.label}</p>}
              <ul className="px-2">
                {g.items.map((item) => <NavRow key={item.href} item={item} small={small} active={isActive(path, item.href)} badge={item.href === '/inbox' ? flags.unread : 0} />)}
              </ul>
            </section>
          ))}
        </m.div>
        <button
          type="button" aria-expanded={!small}
          onClick={() => { remember('rail', small ? 'wide' : 'small'); setSmall(!small); }}
          className={cn('flex shrink-0 items-center gap-3 border-t border-chrome-rule text-sm text-chrome-muted hover:bg-chrome-active hover:text-on-chrome focus-visible:-outline-offset-2', small ? 'justify-center' : 'px-4')}
        >
          <Toggle className="size-4.5" aria-hidden="true" /><span className={small ? 'sr-only' : ''}>{small ? 'Show names' : 'Icons only'}</span>
        </button>
      </m.div>
    </nav>
  );
}

function NavRow({ item, active, badge, small }: { item: NavItem; active: boolean; badge: number; small: boolean }) {
  const Icon = item.icon;
  return (
    <li>
      <Link
        href={item.href} title={small ? item.label : undefined} aria-current={active ? 'page' : undefined}
        className={cn(
          'tap relative flex min-h-11 items-center gap-3 rounded-sm px-3 text-sm transition-colors duration-100 pointer-fine:min-h-9',
          small ? 'justify-center px-0' : '',
          active ? 'font-semibold text-on-chrome' : 'text-[#dbe6de] hover:bg-chrome-active/60 hover:text-on-chrome',
        )}
      >
        {active ? <Marker id="rail" className="absolute inset-0 rounded-sm bg-chrome-active shadow-[inset_0_1px_0_rgb(255_255_255/.07)] before:absolute before:inset-y-2 before:left-0 before:w-[3px] before:rounded-full before:bg-chrome-gold" /> : null}
        <Icon className={cn('relative size-4.5 shrink-0 transition-colors duration-150', active ? 'text-chrome-gold' : 'text-chrome-muted')} aria-hidden="true" />
        <span className={small ? 'sr-only' : 'relative flex-1'}>{item.label}</span>
        <Count n={badge} className={small ? 'absolute -top-0.5 right-0 px-1 text-[0.625rem] leading-4' : 'relative'} />
        <LinkPending />
      </Link>
    </li>
  );
}

/** Phone: Home, Tasks, Projects, Reports and Inbox stay on the bottom bar (Vol 12 p.17). */
export function BottomNav({ flags }: { flags: NavFlags }) {
  const path = usePathname();
  return (
    <nav aria-label="Main" className="safe-bottom glass-chrome fixed inset-x-0 bottom-0 z-30 border-t border-chrome-rule text-on-chrome [--focus:var(--chrome-gold)] lg:hidden print:hidden">
      <m.ul layoutRoot className="grid grid-cols-5">
        {PRIMARY.map((item) => {
          const Icon = item.icon;
          const active = isActive(path, item.href);
          return (
            <li key={item.href}>
              <Link
                href={item.href} aria-current={active ? 'page' : undefined}
                className={cn('tap relative flex min-h-15 flex-col items-center justify-center gap-1 text-xs focus-visible:-outline-offset-2', active ? 'font-semibold' : 'text-chrome-muted')}
              >
                <span className={cn('relative flex h-7 w-12 items-center justify-center transition-colors duration-150', active ? 'text-chrome-gold' : '')}>
                  {active ? <Marker id="bar" className="absolute inset-0 rounded-full bg-chrome-active" /> : null}
                  <Icon className="relative size-5" aria-hidden="true" />
                  {item.href === '/inbox' ? <Count n={flags.unread} className="absolute -top-1 left-7 px-1 text-[0.6875rem] leading-4" /> : null}
                </span>
                {item.label}
                <LinkPending />
              </Link>
            </li>
          );
        })}
      </m.ul>
    </nav>
  );
}

/** Phone: the company name with search and the menu of every section. */
export function TopBar({ flags }: { flags: NavFlags }) {
  return (
    <header className="glass-chrome sticky top-0 z-30 flex min-h-14 items-center justify-between border-b border-chrome-rule pr-1 pl-3 text-on-chrome [--focus:var(--chrome-gold)] lg:hidden print:hidden">
      <Link href="/" aria-label="Luxurycon, home" className="tap flex min-h-11 items-center gap-2.5"><Emblem className="w-8" /><Wordmark className="text-sm" /></Link>
      <div className="flex">
        <SearchPanel flags={flags} small />
        <Link href="/menu" aria-label="Menu" className="tap relative inline-flex size-11 items-center justify-center"><Menu className="size-5" aria-hidden="true" /><LinkPending /></Link>
      </div>
    </header>
  );
}

const MENU = 'glass [--tint:97%] z-50 min-w-60 origin-(--radix-dropdown-menu-content-transform-origin) rounded-lg p-1.5 text-sm text-ink shadow-panel data-[state=closed]:animate-menu-out data-[state=open]:animate-menu-in';
const ITEM = 'flex min-h-11 cursor-pointer items-center gap-3 rounded-sm px-3 outline-none data-highlighted:bg-sunken pointer-fine:min-h-9 [&_svg]:size-4 [&_svg]:text-muted';

const NEW = [
  { href: '/tasks/new', label: 'New task', icon: ListPlus },
  { href: '/reports/log', label: 'Daily log', icon: NotebookPen },
  { href: '/projects/new', label: 'Propose project', icon: FolderPlus },
  { href: '/assist?view=send', label: 'Send a file', icon: FilePlus2 },
];

/** Desktop: search, start something new, the inbox and the account. */
export function DeskBar({ flags, name, authorities, askTwoStep }: { flags: NavFlags; name: string; authorities: string; /** the role needs two-step sign-in and it is not set up */ askTwoStep?: boolean }) {
  const path = usePathname();
  const [theme, setTheme] = useTheme();
  const initials = name.split(/\s+/).slice(0, 2).map((w) => w[0]).join('');
  return (
    <header className="glass sticky top-0 z-30 hidden min-h-16 items-center gap-3 border-b border-rule px-8 lg:flex print:hidden">
      <SearchPanel flags={flags} />
      <div className="ml-auto flex items-center gap-1">
        <Dropdown.Root modal={false}>
          <Dropdown.Trigger className={cn(buttonVariants(), 'group')}>
            <Plus className="transition-transform duration-300 ease-(--ease-spring) group-data-[state=open]:rotate-45" aria-hidden="true" />New
          </Dropdown.Trigger>
          <Dropdown.Portal>
            <Dropdown.Content align="end" sideOffset={6} className={MENU}>
              {NEW.map((n) => <Dropdown.Item key={n.href} asChild><Link href={n.href} className={ITEM}><n.icon aria-hidden="true" />{n.label}</Link></Dropdown.Item>)}
            </Dropdown.Content>
          </Dropdown.Portal>
        </Dropdown.Root>
        <Link href="/inbox" aria-label={flags.unread ? `Inbox, ${flags.unread} unread` : 'Inbox'} className="tap relative ml-2 inline-flex size-11 items-center justify-center rounded-sm text-muted hover:bg-sunken hover:text-ink">
          <Inbox className="size-5" aria-hidden="true" />
          {flags.unread ? <span aria-hidden="true" className="absolute top-0.5 right-0 leading-none"><Pop n={flags.unread} className="num inline-block min-w-4.5 rounded-full bg-brand px-1 text-center text-[0.6875rem] leading-4.5 font-semibold text-on-brand">{flags.unread > 99 ? '99+' : flags.unread}</Pop></span> : null}
          <LinkPending />
        </Link>
        {askTwoStep && path !== '/' ? (
          <Link href="/security" aria-label="Set up two-step sign-in" title="Set up two-step sign-in" className="tap relative inline-flex size-11 items-center justify-center rounded-sm text-gold-ink hover:bg-sunken">
            <ShieldAlert className="size-5" aria-hidden="true" /><LinkPending />
          </Link>
        ) : null}
        <Dropdown.Root modal={false}>
          <Dropdown.Trigger className="group inline-flex max-w-72 items-center gap-2.5 rounded-sm px-2 text-left transition-colors duration-100 hover:bg-sunken">
            <span aria-hidden="true" className="inline-flex size-8 shrink-0 items-center justify-center rounded-full bg-gold-soft text-xs font-semibold text-gold-ink">{initials}</span>
            <span className="truncate text-sm font-semibold">{name}</span>
            <ChevronDown className="size-4 shrink-0 text-muted transition-transform duration-300 ease-(--ease-spring) group-data-[state=open]:rotate-180" aria-hidden="true" />
          </Dropdown.Trigger>
          <Dropdown.Portal>
            <Dropdown.Content align="end" sideOffset={6} className={MENU}>
              <Dropdown.Label className="px-3 py-2">
                <span className="block font-semibold">{name}</span>
                {authorities ? <span className="block text-muted">{authorities}</span> : null}
              </Dropdown.Label>
              <Dropdown.Separator className="my-1 border-t border-rule" />
              <Dropdown.Item asChild><Link href="/security" className={ITEM}><ShieldCheck aria-hidden="true" />My account and two-step sign-in</Link></Dropdown.Item>
              <Dropdown.Separator className="my-1 border-t border-rule" />
              <Dropdown.Label className="px-3 py-1 text-xs text-muted">Appearance</Dropdown.Label>
              <Dropdown.RadioGroup value={theme} onValueChange={(v) => setTheme(v as Theme)}>
                {THEMES.map((t) => (
                  <Dropdown.RadioItem key={t.key} value={t.key} onSelect={(e) => e.preventDefault()} className={ITEM}>
                    <t.icon aria-hidden="true" /><span className="flex-1">{t.label}</span>
                    <Dropdown.ItemIndicator><Check aria-hidden="true" /></Dropdown.ItemIndicator>
                  </Dropdown.RadioItem>
                ))}
              </Dropdown.RadioGroup>
              <Dropdown.Separator className="my-1 border-t border-rule" />
              <Dropdown.Item className={ITEM} onSelect={() => { React.startTransition(() => { void signOut(); }); }}><LogOut aria-hidden="true" />Sign out</Dropdown.Item>
            </Dropdown.Content>
          </Dropdown.Portal>
        </Dropdown.Root>
      </div>
    </header>
  );
}

/** Phone menu screen: the same groups as the desktop sidebar. */
export function MenuList({ flags }: { flags: NavFlags }) {
  return (
    <div className="grid gap-5 sm:grid-cols-2">
      {navGroups(flags).map((g) => (
        <section key={g.label} aria-labelledby={`menu-${g.label}`}>
          <h2 id={`menu-${g.label}`} className="mb-2 text-sm text-muted">{g.label}</h2>
          <ul className="card enter overflow-hidden rounded-lg">
            {g.items.map((item) => (
              <li key={item.href} className="border-b border-rule last:border-b-0">
                <Link href={item.href} className="tap relative flex min-h-13 items-center gap-3 px-4 font-medium hover:bg-sunken focus-visible:-outline-offset-2">
                  <item.icon className="size-5 shrink-0 text-brand" aria-hidden="true" />
                  <span className="flex-1">{item.label}</span>
                  {item.href === '/inbox' && flags.unread ? <span className="num text-sm text-muted">{flags.unread} unread</span> : null}
                  <LinkPending />
                </Link>
              </li>
            ))}
          </ul>
        </section>
      ))}
    </div>
  );
}
