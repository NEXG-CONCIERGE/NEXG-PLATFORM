'use client';

import { Briefcase, Home, Info, MapPin } from 'lucide-react';
import * as React from 'react';

import { ACCURACY_NEEDS_CONFIRMING_M, accuracyBand } from './geolocation';
import { PinMap } from './pin-map';
import { useLocation } from './store';
import type { Place } from './types';

/**
 * Confirm your spot.
 *
 * The step between "roughly here" and an address a rider can
 * find. Addresses, not distance, are what make deliveries late
 * in Nairobi — an estate name and a GPS circle are not a gate.
 *
 * With the Maps keys set, the pin sits on a real map that moves
 * under it, and every move asks for the street name again. Without
 * them it is the drawing below, moved with the nudge buttons.
 *
 * Three things are deliberate:
 *
 * The accuracy circle is drawn and its radius is stated. A
 * laptop fix is routinely several hundred metres wide, and a
 * visitor who can see that moves the pin; one shown a confident
 * marker does not.
 *
 * Above 100 m the pin cannot be confirmed as-is — it has to be
 * moved or explicitly acknowledged. That threshold is the line
 * between an address and a neighbourhood.
 *
 * The free-text fields are the ones no geocoder returns: the
 * gate number, the floor, the landmark, the phone to ring at the
 * gate. They travel to the rider verbatim.
 *
 * `mode="edit"` is the address picker's pencil: the same fields for
 * a place already saved. The pin stays where it was confirmed, so
 * there is no map and no accuracy to answer for, and the place keeps
 * its name unless Home or Work is chosen instead.
 */
const ONCE = 'Just this once';

export function ConfirmPin({
  candidate,
  onConfirm,
  onCancel,
  mode = 'new',
}: {
  candidate: Place & { deviceOnly?: boolean };
  onConfirm: (place: Place) => Promise<void> | void;
  onCancel: () => void;
  mode?: 'new' | 'edit';
}) {
  const { actions, maps } = useLocation();
  const editing = mode === 'edit';
  const [place, setPlace] = React.useState<Place>(candidate);
  /* Where the reading put them, kept so the map can show the circle there. */
  const [reading] = React.useState(() => ({ lat: candidate.lat, lng: candidate.lng }));
  /* Each move asks for coverage and a street name; only the latest answer counts. */
  const moveSeq = React.useRef(0);
  const [unit, setUnit] = React.useState(candidate.unit_no ?? '');
  const [gate, setGate] = React.useState(candidate.gate_no ?? '');
  const [landmark, setLandmark] = React.useState(candidate.landmark ?? '');
  const [phone, setPhone] = React.useState(candidate.rider_phone ?? '');
  /* A new pin is for this once unless they say otherwise. A saved place
     keeps the name it has: Home, Work, or its own. */
  const names: string[] = editing
    ? ['Home', 'Work', ...(['Home', 'Work'].includes(candidate.label) ? [] : [candidate.label])]
    : ['Home', 'Work', ONCE];
  const [saveAs, setSaveAs] = React.useState<string>(editing ? candidate.label : ONCE);
  const [acknowledged, setAcknowledged] = React.useState(false);
  const [saving, setSaving] = React.useState(false);
  const [nudged, setNudged] = React.useState(false);

  const accuracy = place.accuracy_m ?? 0;
  const coarse = accuracy > ACCURACY_NEEDS_CONFIRMING_M;
  const blocked = !editing && coarse && !nudged && !acknowledged;

  /*
   * The pin moved — dragged on the map or nudged. A moved pin is a
   * spot somebody chose, so the accuracy question is answered; the
   * street name and coverage are asked again for the new point.
   */
  async function moveTo(at: { lat: number; lng: number }) {
    const seq = ++moveSeq.current;
    setNudged(true);
    setPlace((p) => ({ ...p, lat: at.lat, lng: at.lng, accuracy_m: Math.min(accuracy, 25) }));
    const [cover, street] = await Promise.all([
      actions.coverage(at.lat, at.lng),
      actions.reverse ? actions.reverse(at.lat, at.lng).catch(() => null) : Promise.resolve(null),
    ]);
    if (seq !== moveSeq.current) return;
    setPlace(
      (p) =>
        ({
          ...p,
          ...cover,
          address_line: street?.address_line ?? null,
          plus_code: street?.plus_code ?? null,
          lat: at.lat,
          lng: at.lng,
        }) as Place,
    );
  }

  function nudge(dLat: number, dLng: number) {
    void moveTo({ lat: place.lat + dLat, lng: place.lng + dLng });
  }

  async function confirm() {
    setSaving(true);
    const label =
      saveAs === ONCE
        ? (place.address_line ?? place.zone ?? place.city ?? 'Pinned location')
        : saveAs;
    /* Home and Work go to the account. So does anything already there
       (only a copy kept in this browser is marked `deviceOnly`); a place
       kept only in this browser stays in it. */
    const named = saveAs === 'Home' || saveAs === 'Work';
    const save = editing ? named || candidate.deviceOnly !== true : saveAs !== ONCE;

    const finished: Place = {
      ...place,
      label,
      unit_no: unit.trim() || null,
      gate_no: gate.trim() || null,
      landmark: landmark.trim() || null,
      rider_phone: phone.trim() || null,
    };

    /* Written to the account when there is one; an anonymous
       visitor's copy stays in their browser. The RPC answers the
       same shape either way so there is one path here. */
    try {
      /* Sent as a new pin is sent: the account matches on the pin itself,
         so the row's id and where a copy is kept are left out. */
      const payload: Record<string, unknown> = { ...finished, save, consent_state: 'granted' };
      delete payload['id'];
      delete payload['deviceOnly'];
      delete payload['last_used_at'];
      await actions.confirm(payload);
    } catch {
      /* The place still works for this visit even if it could not
         be stored. Losing a save is not a reason to stop somebody
         ordering. */
    }

    await onConfirm(finished);
    setSaving(false);
  }

  return (
    <div className="border-border bg-surface mt-3 overflow-hidden rounded-2xl border">
      {/* ─────────────────────────────────────── the circle, stated */}
      {editing ? null : (
        <div className="border-border bg-bg relative border-b px-4 py-3">
          <p className="text-muted flex flex-wrap items-center gap-1.5 text-[0.75rem] font-semibold">
            <Info className="h-3.5 w-3.5 shrink-0" aria-hidden="true" />
            Browser accuracy{' '}
            <span className="text-ink font-extrabold tabular-nums">±{Math.round(accuracy)} m</span>
            <span className="text-muted-light">
              ·{' '}
              {accuracyBand(accuracy) === 'exact'
                ? 'precise enough'
                : 'please confirm the exact spot'}
            </span>
          </p>

          {maps ? (
            <div className="mt-3">
              <PinMap
                apiKey={maps.key}
                mapId={maps.mapId}
                start={reading}
                centre={{ lat: place.lat, lng: place.lng }}
                accuracyM={candidate.accuracy_m ?? 0}
                onSettle={(at) => void moveTo(at)}
              />
            </div>
          ) : (
            <div className="bg-[color:var(--color-border)]/30 relative mt-3 flex h-36 items-center justify-center overflow-hidden rounded-xl">
              {/* The accuracy ring, drawn to scale against the pin so the
              uncertainty is a size rather than a number. */}
              <span
                aria-hidden="true"
                className="bg-ink/10 ring-ink/20 absolute rounded-full ring-1"
                style={{
                  width: `${Math.min(140, 28 + accuracy / 12)}px`,
                  height: `${Math.min(140, 28 + accuracy / 12)}px`,
                }}
              />
              <span className="bg-gold ring-surface relative flex h-8 w-8 items-center justify-center rounded-full ring-4">
                <MapPin className="text-ink h-4 w-4" aria-hidden="true" />
              </span>
              <span className="bg-ink absolute bottom-3 rounded-full px-3 py-1 text-[0.6875rem] font-extrabold text-white">
                Move the pin to your gate or entrance
              </span>
            </div>
          )}

          {/* Keyboard-reachable nudges. A drag-only control is
            unusable without a mouse, and this is on the path to
            paying for something. */}
          <div className="mt-2 flex flex-wrap items-center gap-1.5">
            <span className="text-muted-light text-[0.625rem] font-extrabold uppercase tracking-wide">
              Nudge
            </span>
            {(
              [
                ['North', 0.0002, 0],
                ['South', -0.0002, 0],
                ['East', 0, 0.0002],
                ['West', 0, -0.0002],
              ] as const
            ).map(([label, dLat, dLng]) => (
              <button
                key={label}
                type="button"
                onClick={() => void nudge(dLat, dLng)}
                className="border-border-strong bg-surface hover:border-ink rounded-full border px-2.5 py-1 text-[0.6875rem] font-extrabold transition-colors"
              >
                {label}
              </button>
            ))}
          </div>
        </div>
      )}

      {/* ─────────────────────────────────── what a rider needs */}
      <div className="space-y-2.5 p-4">
        <div>
          <p className="text-sm font-extrabold">{place.address_line ?? 'Your pinned spot'}</p>
          <p className="text-muted-light text-[0.75rem] font-semibold">
            {[place.zone, place.city, place.plus_code].filter(Boolean).join(' · ') ||
              `${place.lat.toFixed(5)}, ${place.lng.toFixed(5)}`}
          </p>
        </div>

        {/* Each field keeps its name above it: once a field is filled in, a
            name shown only as its placeholder is gone, and "12" could be
            the flat or the gate. */}
        <div className="grid gap-3 sm:grid-cols-2">
          <Field
            label="Apartment / floor / room"
            value={unit}
            onChange={setUnit}
            autoComplete="address-line2"
          />
          <Field label="Gate or house number" value={gate} onChange={setGate} />
        </div>
        <Field
          label="Landmark for the rider (e.g. opposite the chemist)"
          value={landmark}
          onChange={setLandmark}
        />
        <Field
          label="Phone for the rider (masked to riders)"
          value={phone}
          onChange={setPhone}
          type="tel"
          inputMode="tel"
          autoComplete="tel"
        />

        <div>
          <p className="text-muted-light mb-1.5 text-[0.625rem] font-extrabold uppercase tracking-[0.12em]">
            Save as
          </p>
          <div className="flex flex-wrap gap-2">
            {names.map((option) => {
              const Icon = option === 'Home' ? Home : option === 'Work' ? Briefcase : null;
              return (
                <button
                  key={option}
                  type="button"
                  aria-pressed={saveAs === option}
                  onClick={() => setSaveAs(option)}
                  className={`flex h-9 max-w-full items-center gap-1.5 rounded-full border px-3.5 text-[0.8125rem] font-bold transition-colors duration-150 ${
                    saveAs === option
                      ? 'bg-ink border-ink text-white'
                      : 'border-border-strong bg-surface [@media(hover:hover)]:hover:border-ink'
                  }`}
                >
                  {Icon ? <Icon className="h-4 w-4 shrink-0" aria-hidden="true" /> : null}
                  <span className="truncate">{option}</span>
                </button>
              );
            })}
          </div>
        </div>

        {/* Coverage, before anything is saved rather than at checkout. */}
        {place.coverage === 'covered' ? (
          <p className="text-success text-[0.75rem] font-extrabold">
            We deliver here{place.zone ? ` · ${place.zone}` : ''}
            {place.eta_min && place.eta_max
              ? ` · ${place.eta_min}–${place.eta_max} min typical`
              : ''}
          </p>
        ) : place.coverage === 'unknown' ? null : (
          <p className="text-danger text-[0.75rem] font-extrabold">{place.message}</p>
        )}

        {blocked ? (
          <label className="border-gold/40 bg-gold/5 flex items-start gap-2 rounded-lg border px-3 py-2">
            <input
              type="checkbox"
              checked={acknowledged}
              onChange={(e) => setAcknowledged(e.target.checked)}
              className="mt-0.5"
            />
            <span className="text-[0.75rem] font-semibold">
              This pin is only accurate to about {Math.round(accuracy)} m — roughly a city block.
              Move it to your gate, or tick to confirm it is close enough.
            </span>
          </label>
        ) : null}

        <p className="text-muted-light text-[0.6875rem] font-semibold">
          Saved places stay on this device for 90 days, and in your account if you sign in. Only the
          pin you confirm is stored — never a history of where you have been.
        </p>

        {/* The one filled button in the picker, in the gold of every other
            main action on the site. */}
        <button
          type="button"
          onClick={() => void confirm()}
          disabled={blocked || saving}
          className="bg-gold text-ink [@media(hover:hover)]:hover:bg-gold/90 h-12 w-full rounded-xl text-[0.9375rem] font-bold transition-[transform,background-color] duration-150 active:scale-[0.98] disabled:opacity-40 disabled:active:scale-100"
        >
          {saving ? 'Saving…' : editing ? 'Save changes' : 'Deliver here'}
        </button>
        {/* Editing leaves by the picker's own Back button. */}
        {editing ? null : (
          <button
            type="button"
            onClick={onCancel}
            className="border-border-strong hover:border-ink h-11 w-full rounded-xl border text-sm font-extrabold transition-colors"
          >
            Back to search
          </button>
        )}
      </div>
    </div>
  );
}

function Field({
  label,
  value,
  onChange,
  ...input
}: {
  label: string;
  value: string;
  onChange: (next: string) => void;
} & Pick<React.ComponentProps<'input'>, 'type' | 'inputMode' | 'autoComplete'>) {
  return (
    <label className="block">
      <span className="text-muted mb-1 block text-xs font-semibold leading-4">{label}</span>
      {/* 16px on a phone: below that iOS zooms the page in on focus. */}
      <input
        autoComplete="off"
        {...input}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        className="border-border-strong focus:border-ink h-11 w-full rounded-xl border bg-transparent px-3.5 text-base font-medium transition-colors duration-150 focus-visible:ring-offset-0 sm:text-[0.9375rem]"
      />
    </label>
  );
}
