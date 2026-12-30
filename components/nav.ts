import {
  AppWindow, Archive, BarChart3, Boxes, Building2, CalendarClock, ClipboardCheck, Contact, Factory, FileText, FolderKanban, Gavel, Handshake, Home, Inbox, LayoutGrid, ListChecks, Rocket,
  ScanText, Settings, ShieldCheck, ShoppingCart, Sparkles, Sprout, Stamp, Target, Ticket, Waypoints, type LucideIcon,
} from 'lucide-react';

/** What of Volume 17 this person may see. Everything is off until management switches it on. */
export type GrowthFlags = { growth: boolean; workshop: boolean; products: boolean; events: boolean; bidding: boolean; estate: boolean; spaces: boolean };
export type NavFlags = { admin: boolean; rollout: boolean; unread: number; growth?: GrowthFlags | null };
export type NavItem = { href: string; label: string; icon: LucideIcon };
export type NavGroup = { label: string; items: NavItem[] };

const HOME = { href: '/', label: 'Home', icon: Home };
const TASKS = { href: '/tasks', label: 'Tasks', icon: ListChecks };
const PROJECTS = { href: '/projects', label: 'Projects', icon: FolderKanban };
const REPORTS = { href: '/reports', label: 'Reports', icon: BarChart3 };
const INBOX = { href: '/inbox', label: 'Inbox', icon: Inbox };

/** Phone: these five stay on the bottom bar (Vol 12 p.17). */
export const PRIMARY: NavItem[] = [HOME, TASKS, PROJECTS, REPORTS, INBOX];

const GROWTH: Array<NavItem & { flag: keyof GrowthFlags }> = [
  { flag: 'workshop', href: '/workshop', label: 'Workshop', icon: Factory }, { flag: 'products', href: '/products', label: 'Software products', icon: AppWindow }, { flag: 'events', href: '/events', label: 'Events', icon: Ticket },
  { flag: 'bidding', href: '/bidding', label: 'Bidding', icon: Gavel }, { flag: 'estate', href: '/estate', label: 'Building units', icon: Building2 }, { flag: 'spaces', href: '/spaces', label: 'Smart Spaces', icon: Sparkles },
  { flag: 'growth', href: '/growth', label: 'Optional functions', icon: Sprout },
];

export function navGroups(flags: NavFlags): NavGroup[] {
  const growth = GROWTH.filter((x) => flags.growth?.[x.flag]).map(({ href, label, icon }) => ({ href, label, icon }));
  return [
    { label: 'Work', items: [HOME, TASKS, { href: '/approvals', label: 'Decisions', icon: Stamp }, INBOX] },
    { label: 'Projects', items: [PROJECTS, REPORTS, { href: '/quality', label: 'Quality', icon: ShieldCheck }, { href: '/contracts', label: 'Contracts', icon: Handshake }] },
    { label: 'Supply', items: [{ href: '/purchasing', label: 'Purchasing', icon: ShoppingCart }, { href: '/stock', label: 'Stock and assets', icon: Boxes }] },
    ...(growth.length ? [{ label: 'Growth', items: growth }] : []),
    {
      label: 'Records',
      items: [
        { href: '/documents', label: 'Documents', icon: FileText }, { href: '/assist', label: 'Assistance', icon: ScanText },
        { href: '/registers', label: 'Registers and forms', icon: ClipboardCheck }, { href: '/custody', label: 'Originals', icon: Archive },
        { href: '/renewals', label: 'Renewals', icon: CalendarClock },
      ],
    },
    {
      label: 'Company',
      items: [
        { href: '/dashboard', label: 'Dashboard', icon: LayoutGrid }, { href: '/office', label: 'People and office', icon: Contact },
        { href: '/results', label: 'My results', icon: Target }, { href: '/routing', label: 'Who decides', icon: Waypoints },
        ...(flags.admin || flags.rollout ? [{ href: '/rollout', label: 'Rollout', icon: Rocket }] : []), ...(flags.admin ? [{ href: '/admin', label: 'Administration', icon: Settings }] : []),
      ],
    },
  ];
}

export function isActive(path: string, href: string) {
  return href === '/' ? path === '/' : path === href || path.startsWith(href + '/');
}
