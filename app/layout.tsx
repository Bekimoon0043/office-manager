import type { Metadata, Viewport } from 'next';
import { cookies } from 'next/headers';
import '@fontsource-variable/inter/index.css';
import '@fontsource-variable/noto-sans-ethiopic/index.css';
import '@fontsource/cinzel/latin-600.css';
import './globals.css';

export const metadata: Metadata = {
  title: { default: 'Luxurycon', template: '%s · Luxurycon' },
  description: 'Luxurycon enterprise management platform',
  manifest: '/manifest.webmanifest',
  robots: { index: false, follow: false },
};

export const viewport: Viewport = {
  width: 'device-width',
  initialScale: 1,
  themeColor: '#032a14',
};

export default async function RootLayout({ children }: { children: React.ReactNode }) {
  // the device decides between light and dark unless the person has chosen (components/theme-choice)
  const theme = (await cookies()).get('theme')?.value;
  return (
    <html lang="en" data-theme={theme === 'light' || theme === 'dark' ? theme : undefined}>
      <body>{children}</body>
    </html>
  );
}
