import type { Metadata } from 'next';
import { KITS } from '@/lib/growth/templates';
import { Badge, PageHeader, RowLink, Section } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Forms and templates' };

export default function TemplatesPage() {
  return (
    <>
      <PageHeader back={{ href: '/registers', label: 'Registers and forms' }} title="Forms and templates" kicker="Growth"><p className="max-w-3xl text-sm text-muted">Fourteen optional forms with ready wording. Choose a template inside the form, replace the words in [brackets] and send it. A template decides nothing.</p></PageHeader>
      <Section title="Forms" count={KITS.length}>
        {KITS.map((k) => { const n = k.sets.reduce((a, s) => a + s.starters.length, 0); return <RowLink key={k.id} href={`/growth/templates/${k.id}`} refText={k.id} title={k.title} meta={<><span>{k.purpose}</span><span>{k.maker} prepares, {k.decider.charAt(0).toLowerCase() + k.decider.slice(1)} decides</span></>} right={<Badge>{n} {n === 1 ? 'template' : 'templates'}</Badge>} />; })}
      </Section>
    </>
  );
}
