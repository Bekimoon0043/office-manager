import type { NextConfig } from 'next';

const nextConfig: NextConfig = {
  // The Dockerfile sets NEXT_OUTPUT=standalone to build a self-contained server for Railway.
  // Without it, 'npm run build' and 'npm start' behave as usual.
  output: process.env.NEXT_OUTPUT === 'standalone' ? 'standalone' : undefined,
  // the local production check builds beside a running dev server, not over it
  distDir: process.env.LOCAL_DIST_DIR || '.next',
  poweredByHeader: false,
  experimental: {
    serverActions: { bodySizeLimit: '1mb' },
  },
  async headers() {
    return [
      {
        source: '/:path*',
        headers: [
          // read only over https; the address of the platform stays on https for a year after a visit
          { key: 'Strict-Transport-Security', value: 'max-age=31536000' },
          { key: 'Cross-Origin-Opener-Policy', value: 'same-origin' },
          { key: 'X-Frame-Options', value: 'DENY' },
          { key: 'X-Content-Type-Options', value: 'nosniff' },
          { key: 'Referrer-Policy', value: 'strict-origin-when-cross-origin' },
          { key: 'Permissions-Policy', value: 'camera=(self), geolocation=(), microphone=()' },
        ],
      },
    ];
  },
};

export default nextConfig;
