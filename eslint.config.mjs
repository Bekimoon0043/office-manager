import { FlatCompat } from '@eslint/eslintrc';

const compat = new FlatCompat({ baseDirectory: import.meta.dirname });

const config = [
  { ignores: ['.next*/**', 'node_modules/**', 'spec_extract/**', 'android/**', 'next-env.d.ts', 'public/sw.js'] },
  ...compat.extends('next/core-web-vitals', 'next/typescript'),
  // The database test harness is plain Node, where 'const db = this' in a factory is intended.
  { files: ['tests/**'], rules: { '@typescript-eslint/no-this-alias': 'off' } },
];

export default config;
