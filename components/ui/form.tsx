import * as React from 'react';
import { CircleAlert } from 'lucide-react';
import { cn } from '@/lib/utils';

const control =
  'block w-full rounded-sm border border-control bg-paper px-3 py-2 text-base text-ink shadow-[inset_0_1px_2px_rgb(5_30_16/.05)] transition-[border-color,box-shadow] duration-150 placeholder:text-muted hover:border-ink focus-visible:border-focus focus-visible:outline-0 focus-visible:shadow-[0_0_0_1px_var(--focus),0_0_0_4px_color-mix(in_srgb,var(--focus)_18%,transparent)] forced-colors:focus-visible:outline-2 disabled:border-rule disabled:bg-sunken disabled:text-muted aria-[invalid=true]:border-danger';

export const Input = React.forwardRef<HTMLInputElement, React.InputHTMLAttributes<HTMLInputElement>>(
  ({ className, ...props }, ref) => <input ref={ref} className={cn(control, 'min-h-11', className)} {...props} />,
);
Input.displayName = 'Input';

export const Textarea = React.forwardRef<HTMLTextAreaElement, React.TextareaHTMLAttributes<HTMLTextAreaElement>>(
  ({ className, rows = 3, ...props }, ref) => <textarea ref={ref} rows={rows} className={cn(control, className)} {...props} />,
);
Textarea.displayName = 'Textarea';

export const Select = React.forwardRef<HTMLSelectElement, React.SelectHTMLAttributes<HTMLSelectElement>>(
  ({ className, children, ...props }, ref) => (
    <select ref={ref} className={cn(control, 'min-h-11', className)} {...props}>
      {children}
    </select>
  ),
);
Select.displayName = 'Select';

export function Label({ className, children, required, ...props }: React.LabelHTMLAttributes<HTMLLabelElement> & { required?: boolean }) {
  return (
    <label className={cn('mb-1.5 block text-sm font-semibold text-ink', className)} {...props}>
      {children}
      {required ? <span className="font-normal text-muted"> (required)</span> : null}
    </label>
  );
}

/** Label, control, help and error as one unit, wired for screen readers. */
export function Field({
  id, label, required, help, error, children, className,
}: {
  id: string; label: string; required?: boolean; help?: string; error?: string | null; children: React.ReactNode; className?: string;
}) {
  return (
    <div className={cn('min-w-0', className)}>
      <Label htmlFor={id} required={required}>{label}</Label>
      {children}
      {help ? <p id={`${id}-help`} className="mt-1 text-sm text-muted">{help}</p> : null}
      {error ? <p id={`${id}-error`} role="alert" className="mt-1 text-sm font-semibold text-danger">{error}</p> : null}
    </div>
  );
}

/** What stopped the form, above its buttons. Nothing is shown without a message. */
export function FormError({ children, id, className }: { children?: React.ReactNode; id?: string; className?: string }) {
  if (!children) return null;
  return (
    <p id={id} role="alert" className={cn('animate-panel-in flex gap-2.5 rounded-sm border border-danger/50 bg-danger-soft px-3 py-2.5 text-sm font-semibold text-danger', className)}>
      <CircleAlert className="mt-px size-4.5 shrink-0" aria-hidden="true" /><span className="min-w-0">{children}</span>
    </p>
  );
}

/** One group of a form: a card with a heading and fields in a single column. */
export function FormPanel({ title, description, children, className }: { title?: React.ReactNode; description?: React.ReactNode; children: React.ReactNode; className?: string }) {
  return (
    <section className={cn('card enter mb-5 rounded-lg', className)}>
      {title ? (
        <div className="border-b border-rule px-4 py-3 sm:px-5">
          <h2 className="text-base">{title}</h2>
          {description ? <p className="mt-0.5 text-sm text-muted">{description}</p> : null}
        </div>
      ) : null}
      <div className="space-y-5 px-4 py-5 sm:px-5">{children}</div>
    </section>
  );
}

/** The buttons that end a form. On phones they stay in reach above the bottom bar. */
export function FormActions({ children, className }: { children: React.ReactNode; className?: string }) {
  return (
    <div className={cn('sticky bottom-[calc(3.75rem+env(safe-area-inset-bottom))] z-20 -mx-3 flex flex-wrap items-center gap-2 glass border-t border-rule px-3 py-3 sm:-mx-5 sm:px-5 lg:static lg:mx-0 lg:border-0 lg:bg-transparent! lg:p-0 lg:backdrop-filter-none!', className)}>
      {children}
    </div>
  );
}
