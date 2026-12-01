'use client';

import dynamic from 'next/dynamic';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { CalendarDays, Clock3 } from 'lucide-react';
import { BookingsBoard } from '../bookings-board';
import type { HolidayRow } from '../hours-vocab';
import type { BookingBoardData } from '@/lib/booking/board-data';
import { HolidayList } from '../holiday-hours';
import { HolidaysCard } from './holidays';
import { dateAdd, localDate, type DayHours } from './model';
import { HoursView } from './views';
import { SetupHours } from './setup-hours';
import styles from './workspace.module.css';

const BookingWorkspace = dynamic(() =>
  import('../booking/workspace').then((module) => module.MerchantBookingWorkspace),
);

export function LiveAvailability({
  hours,
  dateHours,
  now,
  activities,
  canEdit,
  hoursMessage,
  legacyHoursHref,
  initialBookingId,
  board,
  holidays,
}: {
  hours: DayHours[] | null;
  dateHours: Record<string, DayHours>;
  now: string;
  activities: { id: string; name: string }[];
  canEdit: boolean;
  hoursMessage?: string;
  legacyHoursHref?: string;
  initialBookingId?: string;
  /** The main-database bookings board, used while the booking engine is not hosted. */
  board?: BookingBoardData;
  /** Null when the database has no holiday calendar yet. */
  holidays?: HolidayRow[] | null;
}) {
  const router = useRouter();
  const [tab, setTab] = useState<'hours' | 'bookings'>(initialBookingId ? 'bookings' : 'hours');
  const [date, setDate] = useState(() => localDate(now));
  const [editing, setEditing] = useState(false);
  return (
    <div className={styles.root}>
      <div className="av-workspace" data-availability-workspace>
        <header className="av-page-heading">
          <div>
            <h1>Availability</h1>
            <p>Manage your opening hours, resources and scheduled work.</p>
          </div>
        </header>
        <div className="av-tabs" aria-label="Availability view">
          <button type="button" aria-pressed={tab === 'hours'} onClick={() => setTab('hours')}>
            <Clock3 size={16} /> Opening hours
          </button>
          <button
            type="button"
            aria-pressed={tab === 'bookings'}
            onClick={() => setTab('bookings')}
          >
            <CalendarDays size={16} /> Resources and bookings
          </button>
        </div>
        {tab === 'bookings' ? (
          board ? (
            <div className="av-card">
              <BookingsBoard {...board} />
            </div>
          ) : (
            <BookingWorkspace initialBookingId={initialBookingId} />
          )
        ) : (
          <>
            {hours ? (
              <div className="av-date-toolbar">
                <button className="av-button" onClick={() => setDate(dateAdd(date, -7))}>
                  Previous week
                </button>
                <button className="av-button" onClick={() => setDate(localDate(now))}>
                  This week
                </button>
                <button className="av-button" onClick={() => setDate(dateAdd(date, 7))}>
                  Next week
                </button>
              </div>
            ) : null}
            {/* The workspace is one screen tall and its cards would share
                that height. Scrolling the tab as one column lets the week
                and the holidays each keep theirs. */}
            <div className="min-h-0 flex-1 overflow-y-auto">
              {hours ? (
                <HoursView
                  s={{ hours, dateHours, now, events: [] }}
                  date={date}
                  onEdit={canEdit ? () => setEditing(true) : undefined}
                  onSelect={() => {}}
                />
              ) : (
                <section className="av-card">
                  <h2>Opening hours</h2>
                  <p role="status">{hoursMessage}</p>
                  {legacyHoursHref && (
                    <Link href={legacyHoursHref} className="av-link">
                      Open existing hours
                    </Link>
                  )}
                </section>
              )}
              {holidays ? (
                canEdit ? (
                  <section className="av-card mt-4" aria-labelledby="av-holidays-title">
                    <div className="av-card-heading">
                      <h2 id="av-holidays-title">Public holidays</h2>
                    </div>
                    <HolidayList holidays={holidays} branchId={null} branchName="every branch" />
                  </section>
                ) : (
                  <HolidaysCard holidays={holidays} canEdit={false} />
                )
              ) : null}
            </div>
          </>
        )}
      </div>
      {editing && (
        <SetupHours
          open
          activities={activities}
          onClose={() => setEditing(false)}
          onUnavailable={legacyHoursHref ? () => router.push(legacyHoursHref) : undefined}
        />
      )}
    </div>
  );
}
