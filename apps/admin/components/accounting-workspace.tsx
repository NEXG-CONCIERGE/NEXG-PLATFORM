'use client';

import * as React from 'react';

export function AccountingWorkspace({ src, title }: { src: string; title: string }) {
  const [page, setPage] = React.useState<Document | 'error' | null>(null);
  const [attempt, setAttempt] = React.useState(0);
  const frame = React.useRef<HTMLIFrameElement>(null);
  function loaded() {
    try {
      const doc = frame.current?.contentDocument;
      setPage(doc?.querySelector('.fi-body') ? doc : 'error');
    } catch {
      setPage('error');
    }
  }
  React.useEffect(() => {
    if (!page || page === 'error') return;
    const touch = (event: Event) => {
      if (event.isTrusted) window.dispatchEvent(new Event('accounting-activity'));
    };
    // Input inside an iframe does not bubble to the console's idle timer.
    const events = ['pointerdown', 'keydown', 'wheel', 'touchstart'] as const;
    for (const type of events) page.addEventListener(type, touch, { passive: true });
    return () => {
      for (const type of events) page.removeEventListener(type, touch);
    };
  }, [page]);

  return (
    <section aria-label="Accounting workspace" className="rounded-2xl bg-white">
      {!page && (
        <p role="status" className="p-3 text-sm">
          Opening Accounting…
        </p>
      )}
      {page === 'error' ? (
        <div className="space-y-3 p-5">
          <p role="alert">The accounting workspace could not open.</p>
          <button
            type="button"
            className="rounded-lg border px-4 py-2 font-semibold"
            onClick={() => {
              setPage(null);
              setAttempt(attempt + 1);
            }}
          >
            Try again
          </button>
        </div>
      ) : (
        <iframe
          key={attempt}
          ref={frame}
          title={title}
          src={src}
          onLoad={loaded}
          onError={() => setPage('error')}
          className="block h-[calc(100dvh-10rem)] min-h-96 w-full rounded-2xl border-0"
        />
      )}
    </section>
  );
}
