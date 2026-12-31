import type { Queue, ReportsHome } from '@/lib/reports';

export type Corrections = {
  disputes: Array<{ id: string; ref: string; fact: string; was: string; now: string; state: string; raised_by: string; reviewer: string | null; due_at: string | null; report_date: string; subject: string | null; mine: boolean }>;
  amendments: Array<{ report_id: string; edition: number; subject: string | null; title: string | null; report_date: string; at: string; reason: string | null }>;
  unreconciled: Array<{ id: string; name: string; queue: Queue }>;
};

export type { ReportsHome };
