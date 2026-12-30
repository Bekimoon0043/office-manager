import * as React from 'react';
import { cn } from '@/lib/utils';
import { TableFrame } from '@/components/ui/table-frame';

/**
 * Figures to compare. It scrolls inside its own frame, sideways on phones, with the heading row in
 * view. Use it inside a Section. stickyFirst keeps the first column in view as well.
 */
export function Table({ label, head, children, minWidth, stickyFirst, className }: {
  /** says what the table holds, for screen readers */
  label: string;
  /** <Th> cells */
  head: React.ReactNode;
  /** <Tr> rows */
  children: React.ReactNode;
  /** for example "40rem": the width under which the table scrolls sideways */
  minWidth?: string; stickyFirst?: boolean; className?: string;
}) {
  return (
    <TableFrame label={label}>
      <table
        style={minWidth ? { minWidth } : undefined}
        className={cn('w-full text-left text-sm', stickyFirst ? '[&_tr>*:first-child]:sticky [&_tr>*:first-child]:left-0 [&_tr>*:first-child]:z-1 [&_tbody_tr>*:first-child]:bg-paper [&_tbody_tr>*:first-child]:transition-colors [&_tbody_tr>*:first-child]:duration-100 [&_tbody_tr:hover>*:first-child]:bg-ground [&_thead_tr>*:first-child]:z-3' : '', className)}
      >
        <thead className="sticky top-0 z-2 bg-sunken"><tr>{head}</tr></thead>
        <tbody>{children}</tbody>
      </table>
    </TableFrame>
  );
}

type ThProps = React.ThHTMLAttributes<HTMLTableCellElement> & { num?: boolean };
export function Th({ num, className, scope = 'col', ...props }: ThProps) {
  return <th scope={scope} className={cn('bg-sunken px-3 py-2.5 text-xs font-semibold whitespace-nowrap text-muted first:pl-4 last:pr-4', num ? 'text-right' : '', className)} {...props} />;
}
export function Tr({ className, ...props }: React.HTMLAttributes<HTMLTableRowElement>) {
  return <tr className={cn('border-b border-rule transition-colors duration-100 last:border-b-0 hover:bg-ground', className)} {...props} />;
}
/** num: right-aligned with figures in columns */
export function Td({ num, className, ...props }: React.TdHTMLAttributes<HTMLTableCellElement> & { num?: boolean }) {
  return <td className={cn('px-3 py-2.5 align-top first:pl-4 last:pr-4', num ? 'num text-right whitespace-nowrap' : '', className)} {...props} />;
}
