'use client';

import * as React from 'react';

export function AccountingWorkspace() {
  const [state, setState] = React.useState<'loading' | 'ready' | 'error'>('loading');
  const [attempt, setAttempt] = React.useState(0);
  const frame = React.useRef<HTMLIFrameElement>(null);
  function loaded() {
    try {
      setState(frame.current?.contentDocument?.getElementById('root') ? 'ready' : 'error');
    } catch {
      setState('error');
    }
  }
  React.useEffect(() => {
    const child = frame.current?.contentWindow;
    if (state !== 'ready' || !child) return;
    const touch = (event: Event) => {
      if (event.isTrusted) window.dispatchEvent(new Event('accounting-activity'));
    };
    // Input inside an iframe does not bubble to the console's idle timer.
    const events = ['pointerdown', 'keydown', 'wheel', 'touchstart'] as const;
    for (const type of events) child.addEventListener(type, touch, { passive: true });
    return () => {
      for (const type of events) child.removeEventListener(type, touch);
    };
  }, [state]);

  return (
    <section aria-label="Accounting workspace" className="rounded-2xl bg-white">
      {state === 'loading' && (
        <p role="status" className="p-3 text-sm">
          Opening Accounting…
        </p>
      )}
      {state === 'error' ? (
        <div className="space-y-3 p-5">
          <p role="alert">The accounting workspace could not open.</p>
          <button
            type="button"
            className="rounded-lg border px-4 py-2 font-semibold"
            onClick={() => {
              setState('loading');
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
          title="NexG Accounting workspace"
          src="/accounting/workspace"
          onLoad={loaded}
          onError={() => setState('error')}
          className="block h-[calc(100dvh-10rem)] min-h-96 w-full rounded-2xl border-0"
        />
      )}
    </section>
  );
}
