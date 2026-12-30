import { choose } from '@/lib/stock';

type Words = Record<string, string>;
export const MODE: Record<string, { label: string; tone: 'neutral' | 'ok' | 'warn' | 'danger' | 'gold' | 'info' }> = {
  off: { label: 'Off', tone: 'neutral' }, asked: { label: 'Waiting for a decision', tone: 'gold' }, approved: { label: 'Approved, not started', tone: 'info' }, on: { label: 'In use', tone: 'ok' },
  stopped: { label: 'Stopped', tone: 'danger' }, over: { label: 'Trial over', tone: 'warn' }, deferred: { label: 'Put off', tone: 'neutral' }, rejected: { label: 'Refused', tone: 'neutral' },
};
export const UNIT_KIND: Words = { location: 'Workshop or place', work_center: 'Work center', cost_center: 'Cost center', business_unit: 'Business unit', company: 'Separate company' };
export const ORIGIN: Words = { project: 'A project needs it', replenishment: 'Refill the store', prototype: 'Try something new' };
export const ROUTE: Words = { make: 'Make it here', buy: 'Buy it', subcontract: 'Let another workshop do it' };
export const RESULT: Words = { pass: 'Passed', hold: 'Hold', fail: 'Failed' };
export const STAGE: Words = { idea: 'Idea', discovery: 'Discovery', prototype: 'Prototype', trial: 'Trial', active: 'Active', restricted: 'Restricted', retired: 'Retired' };
export const PRIORITY: Words = { high: 'High', normal: 'Normal', low: 'Low' };
export const POINTS: Words = { install: 'It installs', sample: 'The sample opens', saved: 'Saved work opens again', output: 'The output is right', licence: 'Access works as agreed', recovery: 'The way back works' };
export const BILLING: Words = { subscription: 'Subscription', one_time: 'Paid once', event_fee: 'Fee per event', commission: 'Commission' };
export const GROUP: Words = { expand: 'Open the next group', pause: 'Pause', resume: 'Continue', close: 'Close the release' };
export const BUILD_NEXT: Record<string, string[]> = { proposed: ['designed'], designed: ['building'], building: ['inspected', 'correcting'], inspected: ['accepted', 'correcting'], correcting: ['inspected'] };
export const BUILD: Words = { proposed: 'Proposed', designed: 'Designed', building: 'Being built', inspected: 'Inspected', correcting: 'Being corrected', accepted: 'Accepted', handed_over: 'Handed over' };
export const BASIS: Words = { equipment: 'The equipment', drawing: 'The drawing', software: 'The software', setting: 'The settings', all: 'All of them' };
export const ENTRY: Words = { first: 'First entry', repeat: 'Already entered', reentry: 'Entered again', refused: 'Refused' };
export const options = (w: Words, keys: string[] = Object.keys(w)) => choose(Object.fromEntries(keys.map((k) => [k, w[k]])));
