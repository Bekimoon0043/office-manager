'use client';

import * as React from 'react';
import * as Dialog from '@radix-ui/react-dialog';
import { X } from 'lucide-react';

const FIELD = 'input:not([type=hidden]):not([disabled]), select:not([disabled]), textarea:not([disabled])';

/**
 * With a mouse and keyboard the first field gets the focus. Without a field, or on touch screens
 * where it would push the keyboard over the text, the dialog itself does.
 */
export function firstFocus(e: Event) {
  e.preventDefault();
  const box = e.currentTarget as HTMLElement;
  const field = window.matchMedia('(pointer: fine)').matches ? box.querySelector<HTMLElement>(FIELD) : null;
  (field ?? box).focus();
}

/** A dialog: a sheet from the bottom on phones, centred on larger screens. The body scrolls, the title stays. */
export function Modal({
  open, onOpenChange, trigger, title, describedBy, children,
}: {
  open: boolean; onOpenChange: (open: boolean) => void; trigger?: React.ReactNode; title: React.ReactNode;
  /** id of the text that explains the dialog */
  describedBy?: string; children: React.ReactNode;
}) {
  return (
    <Dialog.Root open={open} onOpenChange={onOpenChange}>
      {trigger ? <Dialog.Trigger asChild>{trigger}</Dialog.Trigger> : null}
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 z-40 bg-overlay data-[state=closed]:animate-fade-out data-[state=open]:animate-fade-in" />
        <Dialog.Content
          aria-describedby={describedBy} tabIndex={-1} onOpenAutoFocus={firstFocus}
          className="fixed inset-x-0 bottom-0 z-50 flex max-h-[92dvh] flex-col overflow-hidden rounded-t-xl bg-raised text-ink shadow-panel outline-none data-[state=closed]:pointer-events-none data-[state=closed]:animate-sheet-out data-[state=open]:animate-sheet-in sm:inset-0 sm:m-auto sm:h-fit sm:max-h-[88dvh] sm:w-[calc(100%-2rem)] sm:max-w-xl sm:rounded-xl sm:data-[state=closed]:animate-dialog-out sm:data-[state=open]:animate-dialog-in"
        >
          <div className="flex shrink-0 items-start justify-between gap-3 border-b border-rule py-2 pr-2 pl-4 sm:py-2.5 sm:pr-3 sm:pl-6">
            <Dialog.Title className="py-2 text-lg">{title}</Dialog.Title>
            <Dialog.Close asChild>
              <button type="button" aria-label="Close" className="inline-flex size-11 shrink-0 items-center justify-center rounded-sm text-muted hover:bg-sunken hover:text-ink"><X className="size-5" aria-hidden="true" /></button>
            </Dialog.Close>
          </div>
          <div className="min-h-0 flex-1 overflow-y-auto">{children}</div>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}

export const ModalClose = Dialog.Close;
export const MODAL_BODY = 'space-y-5 px-4 pt-4 pb-[max(1.25rem,env(safe-area-inset-bottom))] sm:px-6';
