import type { Me } from '@/lib/session';

export type RoleWorkspaceLink = {
  href: string;
  label: string;
  description: string;
};

export type RoleProfile = {
  code: string;
  name: string;
  description: string;
  links: RoleWorkspaceLink[];
};

const PROFILES: Record<string, Omit<RoleProfile, 'code'>> = {
  MGT: {
    name: 'Management',
    description: 'Set direction, clear company-level blocks, and make the decisions that keep work moving.',
    links: [
      { href: '/dashboard', label: 'Company dashboard', description: 'See company-wide work, risk, and coverage.' },
      { href: '/approvals', label: 'Decision desk', description: 'Review decisions waiting for management.' },
      { href: '/office', label: 'People and office', description: 'Follow people, cases, and ownership.' },
      { href: '/admin/exceptions', label: 'Exception queue', description: 'Resolve blocks, conflicts, and failed automation.' },
    ],
  },
  TEC: {
    name: 'Technical authority',
    description: 'Protect technical quality by reviewing designs, evidence, inspections, and project decisions.',
    links: [
      { href: '/quality', label: 'Quality', description: 'Follow inspections, defects, and acceptance.' },
      { href: '/projects', label: 'Projects', description: 'Open a project for its technical records.' },
      { href: '/approvals', label: 'Decision desk', description: 'Handle technical decisions routed to you.' },
    ],
  },
  FIN: {
    name: 'Financial authority',
    description: 'Control financial exposure by reviewing budgets, purchasing, contracts, and payment decisions.',
    links: [
      { href: '/dashboard', label: 'Financial overview', description: 'See work and decisions with financial impact.' },
      { href: '/purchasing', label: 'Purchasing', description: 'Review requests, orders, and supplier activity.' },
      { href: '/contracts', label: 'Contracts', description: 'Follow contract value, events, and deadlines.' },
      { href: '/approvals', label: 'Decision desk', description: 'Handle financial decisions routed to you.' },
    ],
  },
  LEAD: {
    name: 'Division or work lead',
    description: 'Turn division goals into clear work, keep people unblocked, and accept the work your team delivers.',
    links: [
      { href: '/tasks', label: 'Team tasks', description: 'Assign, prioritize, and accept team work.' },
      { href: '/projects', label: 'Projects', description: 'Follow the projects in your area.' },
      { href: '/office', label: 'People and office', description: 'Handle people and office work for your team.' },
      { href: '/reports', label: 'Reports', description: 'Review daily logs and project updates.' },
    ],
  },
  PM: {
    name: 'Project owner',
    description: 'Move your projects forward by coordinating tasks, decisions, progress, and delivery evidence.',
    links: [
      { href: '/projects', label: 'My projects', description: 'Open the projects you own or lead.' },
      { href: '/tasks', label: 'Project tasks', description: 'Keep project work assigned and moving.' },
      { href: '/reports', label: 'Project reports', description: 'Review updates and delivery records.' },
      { href: '/quality', label: 'Quality', description: 'Track acceptance, inspections, and defects.' },
    ],
  },
  ENG: {
    name: 'Technical contributor',
    description: 'Produce reliable technical work, record evidence, and close the next assigned step.',
    links: [
      { href: '/tasks', label: 'My tasks', description: 'Start with the work assigned to you.' },
      { href: '/projects', label: 'Projects', description: 'Open a project for its technical records.' },
      { href: '/quality', label: 'Quality', description: 'Record checks and resolve defects.' },
    ],
  },
  REV: {
    name: 'Independent reviewer',
    description: 'Give independent, evidence-based review and make the acceptance decision when it is yours.',
    links: [
      { href: '/approvals', label: 'Decision desk', description: 'See reviews and decisions waiting on you.' },
      { href: '/quality', label: 'Quality', description: 'Review inspections, defects, and evidence.' },
      { href: '/reports', label: 'Reports', description: 'Read the records behind the review.' },
      { href: '/documents', label: 'Documents', description: 'Check controlled documents and revisions.' },
    ],
  },
  ACC: {
    name: 'Accountant',
    description: 'Keep financial records complete, traceable, and ready for the next decision.',
    links: [
      { href: '/purchasing', label: 'Purchasing', description: 'Check requests, orders, and payment records.' },
      { href: '/contracts', label: 'Contracts', description: 'Follow commercial obligations and events.' },
      { href: '/reports', label: 'Reports', description: 'Review the financial records and updates.' },
      { href: '/approvals', label: 'Decision desk', description: 'Handle accounting decisions routed to you.' },
    ],
  },
  BUY: {
    name: 'Purchasing executor',
    description: 'Turn approved needs into traceable supplier orders, deliveries, and payment-ready records.',
    links: [
      { href: '/purchasing', label: 'Purchasing', description: 'Run requests, rounds, orders, and shipments.' },
      { href: '/stock', label: 'Stock and assets', description: 'Connect purchasing to what arrived and where it is.' },
      { href: '/tasks', label: 'My tasks', description: 'Work through the next purchasing steps.' },
      { href: '/contracts', label: 'Contracts', description: 'Open supplier and commercial records.' },
    ],
  },
  PROC: {
    name: 'External processor',
    description: 'Process the records assigned to you and return complete, reviewable work to the company.',
    links: [
      { href: '/purchasing', label: 'Assigned purchasing', description: 'Open purchasing work routed to you.' },
      { href: '/documents', label: 'Documents', description: 'Receive and return controlled records.' },
      { href: '/tasks', label: 'My tasks', description: 'See the next processing step.' },
      { href: '/reports', label: 'Reports', description: 'Submit or review required updates.' },
    ],
  },
  STORE: {
    name: 'Custodian',
    description: 'Keep stock, equipment, and custody records accurate from receipt through issue or return.',
    links: [
      { href: '/stock', label: 'Stock and assets', description: 'Receive, count, issue, and transfer stock.' },
      { href: '/purchasing', label: 'Purchasing', description: 'See what is expected to arrive.' },
      { href: '/tasks', label: 'My tasks', description: 'Work through custody and stock actions.' },
      { href: '/office', label: 'People and office', description: 'Connect assets to the people who hold them.' },
    ],
  },
  HOLD: {
    name: 'Asset holder',
    description: 'Confirm the assets in your care and return accurate custody information when asked.',
    links: [
      { href: '/stock', label: 'My assets', description: 'See the assets recorded against you.' },
      { href: '/tasks', label: 'My tasks', description: 'Complete custody confirmations and actions.' },
      { href: '/documents', label: 'Documents', description: 'Read records that accompany your assets.' },
    ],
  },
  DOC: {
    name: 'Document controller',
    description: 'Keep controlled information current, acknowledged, and available to the people who need it.',
    links: [
      { href: '/documents', label: 'Documents', description: 'Issue, revise, and follow controlled documents.' },
      { href: '/registers', label: 'Registers and forms', description: 'Maintain structured company records.' },
      { href: '/reports', label: 'Reports', description: 'Follow acknowledgements and reporting gaps.' },
      { href: '/approvals', label: 'Decision desk', description: 'Handle document decisions routed to you.' },
    ],
  },
  SIGN: {
    name: 'Authorized signatory',
    description: 'Make the formal decisions and signatures assigned to you, with the full record in view.',
    links: [
      { href: '/approvals', label: 'Decision desk', description: 'Open decisions that need your signature or approval.' },
      { href: '/contracts', label: 'Contracts', description: 'Review the agreement behind a decision.' },
      { href: '/documents', label: 'Documents', description: 'Check the controlled record before signing.' },
    ],
  },
  IT: {
    name: 'Platform operator',
    description: 'Keep people, access, routing, and platform operations reliable without changing business ownership.',
    links: [
      { href: '/admin', label: 'Administration', description: 'Manage people, roles, policies, and platform controls.' },
      { href: '/assist', label: 'Assistance', description: 'Monitor platform assistance and service records.' },
      { href: '/dashboard', label: 'Operations dashboard', description: 'See system work and automation health.' },
      { href: '/office', label: 'People and office', description: 'Support employee access and office processes.' },
    ],
  },
  DEV: {
    name: 'Software contributor',
    description: 'Deliver software work with a clear task, a traceable record, and a reviewable release path.',
    links: [
      { href: '/tasks', label: 'My tasks', description: 'Start with the software work assigned to you.' },
      { href: '/products', label: 'Software products', description: 'Open product work and release records.' },
      { href: '/documents', label: 'Documents', description: 'Read the specifications and controlled records.' },
      { href: '/reports', label: 'Reports', description: 'Record progress and delivery updates.' },
    ],
  },
  AUD: {
    name: 'Read-only reviewer',
    description: 'Inspect the company record, follow the evidence, and report findings without changing operational data.',
    links: [
      { href: '/dashboard', label: 'Dashboard', description: 'See the company record and current attention.' },
      { href: '/reports', label: 'Reports', description: 'Review published reports and figures.' },
      { href: '/documents', label: 'Documents', description: 'Read controlled records and acknowledgements.' },
      { href: '/admin/audit', label: 'Audit trail', description: 'Follow recorded changes and access history.' },
    ],
  },
  EMP: {
    name: 'Employee',
    description: 'See the work assigned to you, the projects around it, and the records you need to do it well.',
    links: [
      { href: '/tasks', label: 'My tasks', description: 'Start with the next work assigned to you.' },
      { href: '/projects', label: 'Projects', description: 'Open the context for your work.' },
      { href: '/reports', label: 'Daily reports', description: 'Record what happened and what needs attention.' },
      { href: '/documents', label: 'Documents', description: 'Read the current company records.' },
    ],
  },
};

const PRIORITY = ['MGT', 'TEC', 'FIN', 'IT', 'AUD', 'LEAD', 'PM', 'REV', 'DOC', 'SIGN', 'ACC', 'BUY', 'STORE', 'HOLD', 'PROC', 'DEV', 'ENG', 'EMP'];

export function primaryRole(me: Pick<Me, 'roles'>): string {
  const codes = new Set(me.roles.map((role) => role.role));
  return PRIORITY.find((code) => codes.has(code)) ?? 'EMP';
}

export function roleProfile(me: Pick<Me, 'roles'>): RoleProfile {
  const code = primaryRole(me);
  return { code, ...(PROFILES[code] ?? PROFILES.EMP) };
}
