import type { MetadataRoute } from 'next';

export default function manifest(): MetadataRoute.Manifest {
  return {
    name: 'Luxurycon',
    short_name: 'Luxurycon',
    description: 'Luxurycon enterprise management platform',
    start_url: '/',
    display: 'standalone',
    background_color: '#032a14',
    theme_color: '#032a14',
    icons: [
      { src: '/brand/icon-192.png', sizes: '192x192', type: 'image/png' },
      { src: '/brand/icon-512.png', sizes: '512x512', type: 'image/png' },
      { src: '/brand/icon-maskable.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' },
    ],
  };
}
