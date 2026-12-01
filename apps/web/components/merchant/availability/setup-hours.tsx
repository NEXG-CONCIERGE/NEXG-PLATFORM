'use client';

import * as Dialog from '@radix-ui/react-dialog';
import { useEffect, useState } from 'react';
import { loadSetupHours, saveSetupHours } from '@/app/merchant/setup-hours-actions';
import { HoursEditor } from './forms';
import { validateHours, type DayHours } from './model';
import { emptyWeek, weekFromSaved } from './saved-hours';
import styles from './workspace.module.css';

/** The existing availability hours editor backed by the merchant's own hours. */
export function SetupHours({
  open,
  onClose,
  onSaved,
  activities,
  onUnavailable,
}: {
  open: boolean;
  onClose: () => void;
  /*
   * Not followed by a page refresh. The save is a server action that calls
   * revalidatePath, so its answer already carries the freshly rendered page;
   * refreshing as well rendered the page a second time (about fourteen
   * backend calls for Home) after every save.
   */
  onSaved?: () => void;
  activities: { id: string; name: string }[];
  onUnavailable?: (editor: 'hours') => void;
}) {
  const [hours, setHours] = useState<DayHours[]>(emptyWeek);
  const [baseline, setBaseline] = useState('');
  const [version, setVersion] = useState('');
  const [ambiguous, setAmbiguous] = useState(false);
  const [loading, setLoading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [error, setError] = useState('');
  const dirty = Boolean(version) && baseline !== JSON.stringify(hours);

  useEffect(() => {
    if (!open) return;
    let active = true;
    setLoading(true);
    setError('');
    setMessage('');
    setVersion('');
    void loadSetupHours().then((result) => {
      if (!active) return;
      setLoading(false);
      if (!result.ok) {
        if (result.unavailable && onUnavailable) onUnavailable('hours');
        setError(result.message);
        return;
      }
      const week = weekFromSaved(result.value);
      setHours(week);
      setBaseline(JSON.stringify(week));
      setAmbiguous(result.value.ambiguous);
      setVersion(result.value.version);
    });
    return () => {
      active = false;
    };
  }, [open, onUnavailable]);

  const close = () => {
    if (busy) return;
    if (dirty && !window.confirm('Discard your unsaved changes to opening hours?')) return;
    onClose();
  };

  async function save() {
    const issues = validateHours(hours);
    if (issues.length) {
      setError(issues[0]!);
      return;
    }
    if (
      hours.some(
        (day) => day.state === 'open' && (day.intervals.length !== 1 || day.intervals[0]!.nextDay),
      )
    ) {
      setError(
        'This setup currently supports one same-day opening interval per day. Split, overnight and 24-hour hours are not supported yet.',
      );
      return;
    }
    setBusy(true);
    setError('');
    setMessage('');
    const result = await saveSetupHours(
      hours.map((day) => ({
        day: day.day,
        state: day.state,
        ...(day.state === 'open'
          ? { opens: day.intervals[0]!.start, closes: day.intervals[0]!.end }
          : {}),
      })),
      version,
    );
    setBusy(false);
    if (!result.ok) {
      setError(result.message);
      return;
    }
    const saved = weekFromSaved(result.value);
    setHours(saved);
    setBaseline(JSON.stringify(saved));
    setVersion(result.value.version);
    setMessage('Opening hours saved.');
    onSaved?.();
  }

  return (
    <Dialog.Root
      open={open}
      onOpenChange={(next) => {
        if (!next) close();
      }}
    >
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 z-50 bg-black/35 backdrop-blur-sm" />
        <Dialog.Content
          className="fixed inset-y-0 right-0 z-50 flex w-full max-w-xl flex-col bg-white shadow-xl focus:outline-none"
          aria-describedby="setup-hours-description"
          onEscapeKeyDown={(event) => {
            event.preventDefault();
            close();
          }}
          onPointerDownOutside={(event) => event.preventDefault()}
        >
          <header className="border-border flex items-start justify-between gap-4 border-b px-6 py-5">
            <div>
              <Dialog.Title className="text-xl font-bold">Opening hours</Dialog.Title>
              <p id="setup-hours-description" className="text-muted mt-1 text-sm">
                Set shared business opening hours for{' '}
                {activities.map((item) => item.name).join(', ') || 'your business'}.
              </p>
            </div>
            <button
              type="button"
              onClick={close}
              className="text-xl"
              aria-label="Close opening hours"
            >
              ×
            </button>
          </header>
          <div className={`${styles.root} min-h-0 flex-1 overflow-y-auto px-6 py-5`}>
            <p className="mb-4 text-sm">
              These are business opening hours. Resource availability and booking schedules are
              managed separately.
            </p>
            {loading && <p role="status">Loading your saved hours…</p>}
            {ambiguous && (
              <p role="alert" className="mb-4 text-sm text-red-700">
                Your existing hours need review because their weekday format is unclear. They have
                not been changed.
              </p>
            )}
            {error && (
              <p role="alert" className="mb-4 text-sm text-red-700">
                {error}
              </p>
            )}
            {message && (
              <p role="status" className="mb-4 text-sm text-green-700">
                {message}
              </p>
            )}
            {!loading && version && !ambiguous && (
              <>
                <p className="mb-4 text-sm">
                  One same-day interval per day can be saved here. Split, overnight and 24-hour
                  hours need a separate supported workflow.
                </p>
                <HoursEditor
                  hours={hours}
                  singleIntervalOnly
                  onChange={(next) => {
                    setHours(next);
                    setError('');
                    setMessage('');
                  }}
                />
              </>
            )}
          </div>
          <footer className="border-border flex justify-end gap-3 border-t px-6 py-4">
            <button
              type="button"
              className="border-border rounded-lg border px-4 py-2"
              onClick={close}
            >
              Close
            </button>
            <button
              type="button"
              className="bg-gold rounded-lg px-4 py-2 font-bold disabled:opacity-50"
              onClick={() => void save()}
              disabled={!version || !dirty || loading || busy || ambiguous}
            >
              {busy ? 'Saving…' : 'Save hours'}
            </button>
          </footer>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
