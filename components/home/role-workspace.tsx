import Link from 'next/link';
import { ArrowRight, BriefcaseBusiness } from 'lucide-react';
import type { RoleProfile } from '@/lib/role-profile';
import { LinkPending } from '@/components/link-pending';

export function RoleWorkspace({ profile }: { profile: RoleProfile }) {
  return (
    <section className="card mb-5 overflow-hidden rounded-xl border-brand/20">
      <div className="grid gap-4 border-b border-rule bg-brand-soft/40 px-4 py-4 sm:px-6 sm:py-5 lg:grid-cols-[minmax(0,1fr)_minmax(0,2fr)] lg:items-center">
        <div>
          <p className="flex items-center gap-2 text-sm font-semibold text-brand">
            <BriefcaseBusiness className="size-4" aria-hidden="true" />
            Your role
          </p>
          <h2 className="mt-1 text-xl">{profile.name}</h2>
          <p className="mt-1 max-w-prose text-sm text-muted">{profile.description}</p>
        </div>
        <p className="text-sm text-muted lg:max-w-prose">These are the areas most relevant to your role. Your access is still enforced by the database, and the full navigation remains below.</p>
      </div>
      <ul className="grid gap-0 sm:grid-cols-2 lg:grid-cols-4">
        {profile.links.map((link) => (
          <li key={link.href} className="border-b border-rule last:border-b-0 sm:border-r sm:last:border-r-0 lg:border-b-0">
            <Link href={link.href} className="tap group relative flex h-full min-h-28 flex-col justify-between gap-3 px-4 py-4 transition-colors hover:bg-ground sm:px-5">
              <span>
                <span className="block font-semibold">{link.label}</span>
                <span className="mt-1 block text-sm text-muted">{link.description}</span>
              </span>
              <span className="flex items-center gap-1 text-sm font-semibold text-brand">
                Open <ArrowRight className="size-4 transition-transform group-hover:translate-x-0.5" aria-hidden="true" />
              </span>
              <LinkPending />
            </Link>
          </li>
        ))}
      </ul>
    </section>
  );
}
