'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import { fmtDateTime } from '@/lib/format';
import { Button } from '@/components/ui/button';
import { Input, Select } from '@/components/ui/form';
import { newId, type Option } from '@/components/action';

const SHOW: Record<string, { word: string; cls: string }> = {
  first: { word: 'Let them in', cls: 'bg-ok-soft text-ok' }, reentry: { word: 'Let them in again', cls: 'bg-ok-soft text-ok' },
  repeat: { word: 'Stop: already entered', cls: 'bg-warn-soft text-warn' }, refused: { word: 'Stop: do not let them in', cls: 'bg-danger-soft text-danger' },
};
type Answer = { outcome: string; message: string; registration: string; first_at: string | null };

/** The door: type or scan one registration, read one clear answer, and go on with the next person. */
export function CheckIn({ eventId, sessions }: { eventId: string; sessions: Option[] }) {
  const router = useRouter(), field = React.useRef<HTMLInputElement>(null);
  const [session, setSession] = React.useState(sessions[0]?.value ?? ''), [door, setDoor] = React.useState(''), [code, setCode] = React.useState('');
  const [busy, setBusy] = React.useState(false), [error, setError] = React.useState<string | null>(null), [answer, setAnswer] = React.useState<Answer | null>(null);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    const registration = code.trim();
    if (!registration || busy) return;
    setBusy(true); setError(null); setAnswer(null);
    try {
      const r = await runCommand('booking.enter', { event_id: eventId, session_id: session, registration, entrance: door.trim() || null }, newId());
      if (!r.ok) setError(r.message);
      else { setAnswer({ outcome: String(r.outcome), message: String(r.message ?? ''), registration, first_at: (r.first_at as string | null) ?? null }); setCode(''); router.refresh(); }
    } catch { setError('The entry was not recorded. Check your connection and enter it again.'); }
    setBusy(false); field.current?.focus();
  }
  const show = answer ? SHOW[answer.outcome] ?? SHOW.refused : null;
  return (
    <form onSubmit={submit} className="px-4 py-4 sm:px-5">
      <div className="grid gap-3 sm:grid-cols-2">
        <label className="text-sm font-medium">Session<Select className="mt-1" value={session} onChange={(e) => setSession(e.target.value)}>{sessions.map((s) => <option key={s.value} value={s.value}>{s.label}</option>)}</Select></label>
        <label className="text-sm font-medium">Entrance (optional)<Input className="mt-1" value={door} onChange={(e) => setDoor(e.target.value)} /></label>
      </div>
      <label className="mt-3 block text-sm font-medium" htmlFor="registration">Registration</label>
      <div className="mt-1 flex gap-2"><Input id="registration" ref={field} value={code} onChange={(e) => setCode(e.target.value)} autoComplete="off" autoCapitalize="characters" spellCheck={false} className="num min-h-12 flex-1 text-base" /><Button type="submit" variant="primary" className="min-h-12" disabled={busy || !session}>{busy ? 'Checking' : 'Check in'}</Button></div>
      <div aria-live="assertive" className="mt-3 empty:hidden">
        {error ? <p className="rounded-md bg-danger-soft px-4 py-3 text-sm text-danger">{error}</p> : null}
        {answer && show ? <div className={`rounded-md px-4 py-3 ${show.cls}`}><p className="text-xl font-semibold">{show.word}</p><p className="num text-sm">{answer.registration}. {answer.message}{answer.outcome !== 'first' && answer.first_at ? ` First entry: ${fmtDateTime(answer.first_at)}.` : ''}</p></div> : null}
      </div>
    </form>
  );
}
