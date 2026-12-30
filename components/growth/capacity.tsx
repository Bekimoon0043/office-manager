import { fmtDay, fmtNumber } from '@/lib/format';
import type { Capacity } from '@/lib/growth/types';

/** Free and used working minutes of a work center, day by day, in bars and in figures. */
export function CapacityTable({ days }: { days: Capacity[] }) {
  return (
    <div className="overflow-x-auto"><table className="w-full text-sm">
      <thead><tr className="border-b border-rule text-left text-muted"><th scope="col" className="px-4 py-2 font-medium">Day</th><th scope="col" className="px-2 py-2 font-medium"><span className="sr-only">Used</span></th><th scope="col" className="px-2 py-2 text-right font-medium">Booked</th><th scope="col" className="px-2 py-2 text-right font-medium">Closed</th><th scope="col" className="px-4 py-2 text-right font-medium">Free</th></tr></thead>
      <tbody>{days.map((d) => <tr key={d.day} className="border-b border-rule last:border-b-0">
        <th scope="row" className="px-4 py-2 text-left font-normal whitespace-nowrap">{fmtDay(d.day)}</th>
        <td className="w-1/3 px-2 py-2"><CapacityBar d={d} /></td>
        {d.working ? <><td className="num px-2 py-2 text-right">{fmtNumber(d.booked, 0) || '0'} min</td><td className="num px-2 py-2 text-right">{fmtNumber(d.down, 0) || '0'} min</td><td className="num px-4 py-2 text-right font-semibold">{fmtNumber(d.free, 0) || '0'} min</td></> : <td colSpan={3} className="px-4 py-2 text-right text-muted">No working day</td>}
      </tr>)}</tbody></table></div>
  );
}
export function CapacityBar({ d }: { d: Capacity }) {
  const part = (n: number) => `${d.shift ? Math.min(100, (Number(n) / d.shift) * 100) : 0}%`;
  return <span aria-hidden="true" className="flex h-2 min-w-20 gap-0.5 overflow-hidden rounded-full bg-sunken">{d.working ? <><span className="bg-brand" style={{ width: part(d.booked) }} /><span className="bg-warn" style={{ width: part(d.down) }} /></> : null}</span>;
}
