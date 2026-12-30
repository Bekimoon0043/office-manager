'use client';

import * as m from 'motion/react-m';

/**
 * The mark of the current choice. Put it inside the current element only: when the choice changes
 * it travels to the new place. All marks of one group share the id.
 */
export function Marker({ id, className }: { id: string; className: string }) {
  return <m.span aria-hidden="true" layoutId={id} className={className} />;
}
