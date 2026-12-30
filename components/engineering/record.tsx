import { AttentionRing } from '@/components/motion/attention-ring';
import { NextStep } from '@/components/ui/display';

/** The next step of a technical record. It is rung when `ring` says that a decision or an overdue matter is the reader's. */
export function RecordStep({ ring, ...props }: React.ComponentProps<typeof NextStep> & { ring?: boolean }) {
  const step = <NextStep {...props} />;
  return props.mine && !props.idle ? <AttentionRing on={ring} className="print:hidden">{step}</AttentionRing> : step;
}
