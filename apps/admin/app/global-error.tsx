'use client';

/*
 * Last resort for an error in the root layout itself: plain HTML, since the
 * layout (fonts, styles, toasts) is what failed.
 */
export default function GlobalError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  return (
    <html lang="en">
      <body
        style={{
          fontFamily: 'system-ui, sans-serif',
          padding: '48px 16px',
          maxWidth: 520,
          margin: '0 auto',
        }}
      >
        <h1 style={{ fontSize: 20 }}>The console hit a problem</h1>
        <p style={{ color: '#555', fontSize: 14 }}>
          Try again; if it keeps happening, send the developers the time and the reference below.
        </p>
        {error.digest ? (
          <p style={{ fontFamily: 'monospace', fontSize: 12 }}>Reference {error.digest}</p>
        ) : null}
        <button
          type="button"
          onClick={() => reset()}
          style={{ padding: '10px 16px', fontSize: 14 }}
        >
          Try again
        </button>
      </body>
    </html>
  );
}
