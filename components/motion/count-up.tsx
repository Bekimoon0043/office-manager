import { cn } from '@/lib/utils';

/**
 * A whole number that counts up once when it first appears. The figure in the page is the real one
 * from the start (screen readers, copies and prints get it); the count is a layer above it.
 */
export function CountUp({ value, className }: { value: number; className?: string }) {
  if (!Number.isInteger(value) || value < 2 || value > 999) return <span className={className}>{value}</span>;
  return <span className={cn('num count-up inline-block', className)} style={{ '--to': value } as React.CSSProperties}>{value}</span>;
}
