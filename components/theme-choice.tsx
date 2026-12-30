'use client';

import * as React from 'react';
import { Monitor, Moon, Sun } from 'lucide-react';
import { cn } from '@/lib/utils';

export type Theme = 'system' | 'light' | 'dark';
export const THEMES = [
  { key: 'system', label: 'Device', icon: Monitor },
  { key: 'light', label: 'Light', icon: Sun },
  { key: 'dark', label: 'Dark', icon: Moon },
] as const;

export function remember(name: string, value: string) {
  document.cookie = `${name}=${value}; path=/; max-age=31536000; samesite=lax`;
}

export function applyTheme(theme: Theme) {
  remember('theme', theme);
  if (theme === 'system') delete document.documentElement.dataset.theme;
  else document.documentElement.dataset.theme = theme;
}

export function useTheme(): [Theme, (t: Theme) => void] {
  const [theme, setTheme] = React.useState<Theme>('system');
  React.useEffect(() => {
    const now = document.documentElement.dataset.theme;
    setTheme(now === 'light' || now === 'dark' ? now : 'system');
  }, []);
  return [theme, (t) => { applyTheme(t); setTheme(t); }];
}

/** Light, dark, or as the device is set. Remembered on this device. */
export function ThemeChoice() {
  const [theme, choose] = useTheme();
  return (
    <fieldset>
      <legend className="mb-2 text-sm font-semibold">Appearance</legend>
      <div className="flex max-w-sm rounded-sm border border-control">
        {THEMES.map((t) => (
          <label key={t.key} className={cn('flex min-h-11 flex-1 cursor-pointer items-center justify-center gap-2 text-sm font-semibold first-of-type:rounded-l-[5px] last-of-type:rounded-r-[5px] has-focus-visible:outline-2 has-focus-visible:outline-focus', theme === t.key ? 'bg-brand text-on-brand' : 'text-muted hover:bg-sunken')}>
            <input type="radio" name="theme" value={t.key} checked={theme === t.key} onChange={() => choose(t.key)} className="sr-only" />
            <t.icon className="size-4" aria-hidden="true" />{t.label}
          </label>
        ))}
      </div>
    </fieldset>
  );
}
