'use client';

import * as React from 'react';
import { runCommand } from '@/lib/actions';

const KEY = process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY ?? '';

function keyBytes(base64url: string): Uint8Array {
  const pad = '='.repeat((4 - (base64url.length % 4)) % 4);
  const raw = atob((base64url + pad).replace(/-/g, '+').replace(/_/g, '/'));
  return Uint8Array.from(raw, (c) => c.charCodeAt(0));
}
const b64 = (buf: ArrayBuffer | null) => (buf ? btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '') : '');

/** Lets a person switch on notifications for this phone or computer. The inbox stays the record. */
export function PushToggle() {
  const [state, setState] = React.useState<'loading' | 'unsupported' | 'off' | 'on' | 'denied'>('loading');
  const [pending, setPending] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);

  React.useEffect(() => {
    if (!KEY || !('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) { setState('unsupported'); return; }
    if (Notification.permission === 'denied') { setState('denied'); return; }
    navigator.serviceWorker.getRegistration('/sw.js')
      .then((reg) => reg?.pushManager.getSubscription())
      .then((sub) => setState(sub ? 'on' : 'off'))
      .catch(() => setState('off'));
  }, []);

  async function enable() {
    setPending(true); setError(null);
    try {
      const permission = await Notification.requestPermission();
      if (permission !== 'granted') { setState(permission === 'denied' ? 'denied' : 'off'); return; }
      const reg = await navigator.serviceWorker.register('/sw.js');
      await navigator.serviceWorker.ready;
      const sub = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: keyBytes(KEY) as BufferSource });
      const r = await runCommand('push.subscribe', { endpoint: sub.endpoint, p256dh: b64(sub.getKey('p256dh')), auth: b64(sub.getKey('auth')), user_agent: navigator.userAgent.slice(0, 200) }, crypto.randomUUID());
      if (!r.ok) { await sub.unsubscribe(); setError(r.message); return; }
      setState('on');
    } catch {
      setError('Notifications could not be switched on for this device.');
    } finally {
      setPending(false);
    }
  }

  async function disable() {
    setPending(true); setError(null);
    try {
      const reg = await navigator.serviceWorker.getRegistration('/sw.js');
      const sub = await reg?.pushManager.getSubscription();
      if (sub) {
        await runCommand('push.unsubscribe', { endpoint: sub.endpoint }, crypto.randomUUID());
        await sub.unsubscribe();
      }
      setState('off');
    } catch {
      setError('Notifications could not be switched off. Try again.');
    } finally {
      setPending(false);
    }
  }

  if (state === 'loading') return null;
  return (
    <section aria-labelledby="push-title" className="border-t border-rule first:border-t-0 px-4 py-4">
      <h2 id="push-title" className="font-semibold">Notifications on this device</h2>
      {state === 'unsupported' ? (
        <p className="text-sm text-muted">{KEY ? 'This browser cannot receive notifications. On an iPhone, add the app to the Home Screen first.' : 'Not set up on this installation. Your inbox in the app shows everything.'}</p>
      ) : state === 'denied' ? (
        <p className="text-sm text-muted">Notifications are blocked for this site in the browser settings. Your inbox in the app shows everything.</p>
      ) : (
        <>
          <p className="text-sm text-muted">{state === 'on' ? 'On. This device is told when something is waiting for you. The message shows no project details.' : 'Off. Switch on to be told when work, a decision or a reminder is waiting for you.'}</p>
          <button type="button" disabled={pending} onClick={state === 'on' ? disable : enable} className="mt-3 rounded-sm border border-control bg-paper px-4 text-sm font-semibold hover:bg-sunken disabled:opacity-60">
            {pending ? 'Working…' : state === 'on' ? 'Switch off' : 'Switch on'}
          </button>
        </>
      )}
      {error ? <p role="alert" className="mt-2 text-sm font-semibold text-danger">{error}</p> : null}
    </section>
  );
}
