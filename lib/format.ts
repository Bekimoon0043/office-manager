// Dates are shown in company time (Africa/Addis_Ababa), whatever the device is set to.
export const COMPANY_TZ = 'Africa/Addis_Ababa';

const dateFmt = new Intl.DateTimeFormat('en-GB', { timeZone: COMPANY_TZ, day: '2-digit', month: 'short', year: 'numeric' });
const dateTimeFmt = new Intl.DateTimeFormat('en-GB', {
  timeZone: COMPANY_TZ, day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false,
});
const dayFmt = new Intl.DateTimeFormat('en-GB', { timeZone: COMPANY_TZ, weekday: 'short', day: '2-digit', month: 'short' });

type Dateish = string | Date | null | undefined;

function toDate(v: Dateish): Date | null {
  if (!v) return null;
  // a bare date (YYYY-MM-DD) is a calendar day, not an instant
  const d = typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) ? new Date(v + 'T12:00:00+03:00') : new Date(v);
  return Number.isNaN(d.getTime()) ? null : d;
}

export function fmtDate(v: Dateish): string {
  const d = toDate(v);
  return d ? dateFmt.format(d) : '';
}

export function fmtDateTime(v: Dateish): string {
  const d = toDate(v);
  return d ? dateTimeFmt.format(d) : '';
}

export function fmtDay(v: Dateish): string {
  const d = toDate(v);
  return d ? dayFmt.format(d) : '';
}

/** "in 3 h", "2 d ago": coarse on purpose, the exact time is always shown next to it. */
export function fmtRelative(v: Dateish, now: Date = new Date()): string {
  const d = toDate(v);
  if (!d) return '';
  const mins = Math.round((d.getTime() - now.getTime()) / 60000);
  const abs = Math.abs(mins);
  if (abs === 0) return 'just now';
  const text = abs < 60 ? `${abs} min` : abs < 60 * 36 ? `${Math.round(abs / 60)} h` : `${Math.round(abs / 1440)} d`;
  return mins >= 0 ? `in ${text}` : `${text} ago`;
}

/** Value for <input type="datetime-local"> in company time. */
export function toLocalInput(v: Dateish): string {
  const d = toDate(v);
  if (!d) return '';
  const p = new Intl.DateTimeFormat('en-CA', {
    timeZone: COMPANY_TZ, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false,
  }).formatToParts(d);
  const g = (t: string) => p.find((x) => x.type === t)?.value ?? '';
  return `${g('year')}-${g('month')}-${g('day')}T${g('hour') === '24' ? '00' : g('hour')}:${g('minute')}`;
}

/** A datetime-local value entered in company time, as an ISO instant. Addis Ababa is UTC+3 all year. */
export function fromLocalInput(v: string): string | null {
  if (!v) return null;
  const d = new Date(`${v.length === 16 ? v + ':00' : v}+03:00`);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

export function fmtNumber(v: number | string | null | undefined, digits = 2): string {
  if (v === null || v === undefined || v === '') return '';
  const n = typeof v === 'string' ? Number(v) : v;
  if (!Number.isFinite(n)) return String(v);
  return new Intl.NumberFormat('en-GB', { maximumFractionDigits: digits }).format(n);
}

export function fmtMoney(v: number | string | null | undefined, currency?: string | null): string {
  const n = fmtNumber(v, 2);
  return n ? `${n}${currency ? ' ' + currency : ''}` : '';
}

export function fmtPct(v: number | string | null | undefined): string {
  const n = fmtNumber(v, 1);
  return n === '' ? '' : `${n}%`;
}

export function fmtBytes(v: number | null | undefined): string {
  if (!v) return '';
  if (v < 1024) return `${v} B`;
  if (v < 1024 * 1024) return `${(v / 1024).toFixed(0)} KB`;
  return `${(v / 1024 / 1024).toFixed(1)} MB`;
}

export function todayInCompanyTz(): string {
  return dayInCompanyTz(new Date());
}

/** The company calendar day (YYYY-MM-DD) of an instant. */
export function dayInCompanyTz(v: string | Date): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: COMPANY_TZ, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(v));
}
