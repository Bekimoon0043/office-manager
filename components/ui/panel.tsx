'use client';

import * as React from 'react';
import * as Dialog from '@radix-ui/react-dialog';
import { X } from 'lucide-react';
import { firstFocus } from '@/components/ui/modal';
import { cn } from '@/lib/utils';

/**
 * A panel beside the record: from the right on larger screens, from the bottom on phones. For
 * looking at something without leaving the page. Acts that need an answer use Modal.
 */
export function Panel({ open, onOpenChange, trigger, title, note, describedBy, footer, wide, children }: {
  open: boolean; onOpenChange: (open: boolean) => void; trigger?: React.ReactNode; title: React.ReactNode;
  /** one quiet line under the title */
  note?: React.ReactNode;
  /** id of the text that explains the panel */
  describedBy?: string;
  /** stays in view at the end */
  footer?: React.ReactNode;
  /** for papers and pictures */
  wide?: boolean; children: React.ReactNode;
}) {
  return (
    <Dialog.Root open={open} onOpenChange={onOpenChange}>
      {trigger ? <Dialog.Trigger asChild>{trigger}</Dialog.Trigger> : null}
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 z-40 bg-overlay data-[state=closed]:animate-fade-out data-[state=open]:animate-fade-in" />
        <Dialog.Content
          aria-describedby={describedBy} tabIndex={-1} onOpenAutoFocus={firstFocus}
          className={cn(
            'fixed inset-x-0 bottom-0 z-50 flex max-h-[94dvh] flex-col overflow-hidden rounded-t-xl bg-raised text-ink shadow-panel outline-none data-[state=closed]:animate-sheet-out data-[state=open]:animate-sheet-in',
            'sm:inset-y-3 sm:right-3 sm:left-auto sm:max-h-none sm:w-[calc(100%-1.5rem)] sm:rounded-xl sm:data-[state=closed]:animate-side-out sm:data-[state=open]:animate-side-in',
            wide ? 'sm:max-w-3xl' : 'sm:max-w-md',
          )}
        >
          <div className="flex shrink-0 items-start justify-between gap-3 border-b border-rule py-2 pr-2 pl-4 sm:py-2.5 sm:pr-3 sm:pl-6">
            <div className="min-w-0 py-2">
              <Dialog.Title className="text-lg break-words">{title}</Dialog.Title>
              {note ? <p className="mt-0.5 text-sm text-muted">{note}</p> : null}
            </div>
            <Dialog.Close asChild>
              <button type="button" aria-label="Close" className="inline-flex size-11 shrink-0 items-center justify-center rounded-sm text-muted transition-colors duration-100 hover:bg-sunken hover:text-ink"><X className="size-5" aria-hidden="true" /></button>
            </Dialog.Close>
          </div>
          <div className="min-h-0 flex-1 overflow-y-auto">{children}</div>
          {footer ? <div className="flex shrink-0 flex-wrap items-center gap-2 border-t border-rule px-4 pt-3 pb-[max(0.75rem,env(safe-area-inset-bottom))] sm:px-6">{footer}</div> : null}
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
