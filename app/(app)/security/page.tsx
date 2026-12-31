import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { PageHeader, Section } from '@/components/ui/display';
import { PushToggle } from '@/components/push-toggle';
import { ChangePassword } from './password';
import { TwoStep } from './two-step';

export const metadata: Metadata = { title: 'My account' };

export default async function SecurityPage() {
  const me = await getMe();
  return (
    <>
      <PageHeader title="My account" kicker={[me.person.name, me.person.employee_ref, me.person.email].filter(Boolean).join(' · ')} />
      <Section title="Two-step sign-in" className="mb-5 max-w-3xl"><TwoStep on={me.two_step} /></Section>
      <Section title="Password" className="mb-5 max-w-3xl"><ChangePassword email={me.person.email} /></Section>
      <Section className="max-w-3xl"><PushToggle /></Section>
    </>
  );
}
