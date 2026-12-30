import { Button } from '@/components/ui/button';
import { Input, Select } from '@/components/ui/form';

/** Period and, for figures, which edition of the records is meant. A plain form, so the address can be shared. */
export function Period({ from, to, basis, today }: { from: string; to: string; basis?: string; today: string }) {
  return (
    <form method="get" className="mb-5 grid grid-cols-2 items-end gap-3 text-sm sm:flex sm:flex-wrap print:hidden">
      <label className="font-semibold">From<Input type="date" name="from" defaultValue={from} max={today} className="mt-1 font-normal" /></label>
      <label className="font-semibold">To<Input type="date" name="to" defaultValue={to} max={today} className="mt-1 font-normal" /></label>
      {basis ? <label className="col-span-2 font-semibold">Records<Select name="basis" defaultValue={basis} className="mt-1 font-normal"><option value="latest">As corrected until now</option><option value="original">As recorded each day</option></Select></label> : null}
      <Button type="submit" variant="secondary">Show</Button>
    </form>
  );
}
export const dayParam = (v: string | string[] | undefined) => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v)) ? v : null;
