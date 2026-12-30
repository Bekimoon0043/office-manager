'use client';

import * as React from 'react';

export type DirectoryPerson = { id: string; name: string; job_title: string | null; division_id: string | null };
export type DirectoryDivision = { id: string; code: string; name: string };
export type Directory = { people: DirectoryPerson[]; divisions: DirectoryDivision[]; meId: string };

const Ctx = React.createContext<Directory>({ people: [], divisions: [], meId: '' });

/** Staff directory (names and posts only) and divisions, loaded once by the signed-in layout. */
export function DirectoryProvider({ value, children }: { value: Directory; children: React.ReactNode }) {
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

export function useDirectory() {
  return React.useContext(Ctx);
}
