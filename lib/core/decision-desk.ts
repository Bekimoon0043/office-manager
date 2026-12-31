import { compareDecisions, requestHref } from '@/lib/decisions';
import type { DecisionGate, DecisionQueueItem } from './types';

/** Collapse multiple approval gates into the one request a person sees on the desk. */
export function groupDecisionGates(
  gates: DecisionGate[],
  requesters: Map<string, string>,
  hrefs: Map<string, string>,
): DecisionQueueItem[] {
  const byRequest = new Map<string, DecisionGate[]>();
  for (const gate of gates) byRequest.set(gate.request_id, [...(byRequest.get(gate.request_id) ?? []), gate]);
  const earliest = (values: Array<string | null>) => values.filter((x): x is string => Boolean(x)).sort()[0] ?? null;

  return [...byRequest.values()].map((all) => {
    const mine = all.filter((gate) => gate.mine && gate.state === 'pending');
    const shown = mine.length ? mine : all;
    return {
      id: all[0].request_id,
      href: hrefs.get(all[0].request_id) ?? `/approvals/${all[0].request_id}`,
      ref: all[0].ref, title: all[0].title, mine: mine.length > 0,
      held: shown.some((gate) => gate.state === 'held'), overdue: shown.some((gate) => gate.overdue),
      due: earliest(shown.map((gate) => gate.due_at)), opened: earliest(shown.map((gate) => gate.opened_at)),
      requester: requesters.get(all[0].request_id) ?? null,
      steps: shown.map((gate) => gate.label ?? gate.requirement),
      holders: [...new Set(shown.map((gate) => gate.waiting_on).filter((x): x is string => Boolean(x)))],
    };
  }).sort(compareDecisions);
}

export function decisionRequestMap(
  requests: Array<{ id: string; subject_type: string; subject_id: string }>,
): Map<string, string> {
  return new Map(requests.map((request) => [request.id, requestHref(request)]));
}
