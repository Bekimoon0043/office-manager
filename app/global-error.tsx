'use client';

export default function GlobalError({ reset }: { error: Error; reset: () => void }) {
  return (
    <html lang="en">
      <body style={{ fontFamily: 'system-ui, sans-serif', padding: '3rem 1rem', maxWidth: 560, margin: '0 auto' }}>
        <h1>Something went wrong</h1>
        <p>Nothing was changed. Try again.</p>
        <button type="button" onClick={reset} style={{ minHeight: 44, padding: '0 16px', border: 0, borderRadius: 6, background: '#0b4a26', color: '#ffffff', fontWeight: 600 }}>Try again</button>
      </body>
    </html>
  );
}
