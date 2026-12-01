'use client';

import { Button, Input, Switch, Tag, useToast } from '@nexg/ui';
import { ArrowDown, ArrowUp, ChevronRight, ImagePlus, Pencil, Plus, Trash2, X } from 'lucide-react';
import { useRouter } from 'next/navigation';
import * as React from 'react';

import {
  deleteBanner,
  discardUpload,
  reorderBanners,
  saveBanner,
  setBannerActive,
  type BannerOutcome,
} from '@/app/discovery-banners/actions';
import {
  BANNER_BUCKET,
  BANNER_MAX_BYTES,
  BANNER_TYPES,
  bannerState,
  categoryLabel,
  DISCOVERY_CATEGORIES,
  formatNairobi,
  fromNairobiInput,
  LIMITS,
  tagLabel,
  toNairobiInput,
  type BannerRow,
  type BannerState,
} from '@/lib/discovery-banners';
import { createClient } from '@/lib/supabase/client';

export type BannerView = BannerRow & { image_url: string | null };

/** The colours the first ten cards use, offered as one-click picks. */
const ACCENTS = [
  '#ffb244',
  '#71d19a',
  '#9aabff',
  '#d3a1ff',
  '#ffac8d',
  '#75d6e4',
  '#ff91b1',
  '#7ed8c8',
  '#ffd16e',
  '#ff9c72',
];

const STATE_TAG: Record<BannerState, { label: string; tone: 'gold' | 'neutral' | 'ink' }> = {
  live: { label: 'Live', tone: 'gold' },
  scheduled: { label: 'Scheduled', tone: 'neutral' },
  ended: { label: 'Ended', tone: 'neutral' },
  off: { label: 'Off', tone: 'neutral' },
};

interface Draft {
  id: string | null;
  title: string;
  description: string;
  action_label: string;
  accent: string;
  category_ids: string[];
  /** A picture uploaded in this edit, not yet saved. */
  upload: { path: string; url: string } | null;
  current_image_url: string | null;
  is_active: boolean;
  starts_at: string;
  ends_at: string;
}

function draftOf(banner: BannerView | null): Draft {
  return banner
    ? {
        id: banner.id,
        title: banner.title,
        description: banner.description,
        action_label: banner.action_label,
        accent: banner.accent,
        category_ids: banner.category_ids,
        upload: null,
        current_image_url: banner.image_url,
        is_active: banner.is_active,
        starts_at: toNairobiInput(banner.starts_at),
        ends_at: toNairobiInput(banner.ends_at),
      }
    : {
        id: null,
        title: '',
        description: '',
        action_label: '',
        accent: ACCENTS[0]!,
        category_ids: [],
        upload: null,
        current_image_url: null,
        is_active: true,
        starts_at: '',
        ends_at: '',
      };
}

/**
 * The card as Discovery draws it (discovery/src/components/HomepageFeatureCarousel.tsx and
 * homepage.css), so staff see what visitors will.
 */
export function BannerPreview({
  title,
  description,
  action,
  accent,
  categoryId,
  imageUrl,
  className,
}: {
  title: string;
  description: string;
  action: string;
  accent: string;
  categoryId: string | undefined;
  imageUrl: string | null;
  className?: string;
}) {
  const [broken, setBroken] = React.useState(false);
  React.useEffect(() => setBroken(false), [imageUrl]);
  return (
    <div
      className={`relative isolate flex aspect-[1.75] min-h-[200px] flex-col justify-end overflow-hidden rounded-3xl bg-[#172126] p-6 text-left shadow-[0_14px_34px_rgba(0,0,0,0.22)] ${className ?? ''}`}
    >
      {imageUrl && !broken ? (
        // eslint-disable-next-line @next/next/no-img-element -- a Storage or website URL, shown as is
        <img
          src={imageUrl}
          alt=""
          className="absolute inset-0 -z-20 h-full w-full object-cover"
          onError={() => setBroken(true)}
        />
      ) : (
        <span className="absolute inset-0 -z-20 grid place-items-center text-xs font-semibold text-white/50">
          {imageUrl ? 'The picture could not be loaded here' : 'Upload a picture'}
        </span>
      )}
      <span
        aria-hidden="true"
        className="absolute inset-0 -z-10"
        style={{
          background:
            'radial-gradient(ellipse 112% 132% at 0% 100%,rgba(5,9,10,.74) 0%,rgba(5,9,10,.56) 34%,rgba(5,9,10,.28) 62%,rgba(5,9,10,0) 100%),linear-gradient(0deg,rgba(5,9,10,.28) 0%,rgba(5,9,10,.12) 25%,transparent 58%)',
        }}
      />
      {categoryId && (
        <span className="absolute left-5 top-4 rounded-full bg-[rgba(8,13,15,0.82)] px-3 py-2 text-[10px] font-bold uppercase tracking-[0.075em] text-[#ffd27b]">
          {tagLabel(categoryId)}
        </span>
      )}
      <span className="flex max-w-[94%] flex-col items-start gap-1 text-[#f6f0e4]">
        <span className="line-clamp-2 max-w-[32ch] text-[22px] font-bold leading-[1.08] tracking-[-0.035em] [text-shadow:0_1px_8px_rgba(0,0,0,.72)]">
          {title || 'Title'}
        </span>
        <span className="text-[12px] leading-normal text-[#fffaf0] [text-shadow:0_1px_8px_rgba(0,0,0,.72)]">
          {description || 'Description'}
        </span>
        <span
          className="mt-1 inline-flex items-center gap-1 rounded-full px-4 py-2.5 text-sm font-bold text-[#171514] shadow-[0_3px_10px_rgba(0,0,0,0.24)]"
          style={{ background: /^#[0-9a-f]{6}$/i.test(accent) ? accent : '#ffc259' }}
        >
          {action || 'Button text'}
          <ChevronRight className="h-4 w-4" aria-hidden="true" />
        </span>
      </span>
    </div>
  );
}

export function BannerManager({ banners, canEdit }: { banners: BannerView[]; canEdit: boolean }) {
  const router = useRouter();
  const { toast } = useToast();
  const [editing, setEditing] = React.useState<Draft | null>(null);
  const [busy, setBusy] = React.useState<string | null>(null);

  const report = (result: BannerOutcome, done: string) => {
    toast({
      title: result.ok ? done : 'Not saved',
      description: result.ok ? undefined : result.message,
      tone: result.ok ? 'success' : 'danger',
    });
    if (result.ok) router.refresh();
    return result.ok;
  };

  const move = async (index: number, direction: -1 | 1) => {
    const ids = banners.map((b) => b.id);
    const other = index + direction;
    if (other < 0 || other >= ids.length) return;
    [ids[index], ids[other]] = [ids[other]!, ids[index]!];
    setBusy(`move-${banners[index]!.id}`);
    report(await reorderBanners(ids), 'Order saved');
    setBusy(null);
  };

  const toggle = async (banner: BannerView, next: boolean) => {
    setBusy(`toggle-${banner.id}`);
    report(
      await setBannerActive(banner.id, next),
      next ? 'Banner switched on' : 'Banner switched off',
    );
    setBusy(null);
  };

  const remove = async (banner: BannerView) => {
    if (
      !window.confirm(
        `Delete “${banner.title}”? It leaves the Discovery page, and this can't be undone.`,
      )
    )
      return;
    setBusy(`delete-${banner.id}`);
    if (report(await deleteBanner(banner.id), 'Banner deleted') && editing?.id === banner.id) {
      setEditing(null);
    }
    setBusy(null);
  };

  const live = banners.filter((b) => bannerState(b) === 'live');

  return (
    <div className="grid gap-6 xl:grid-cols-[minmax(0,1fr)_30rem]">
      <section className="min-w-0">
        <div className="mb-3 flex flex-wrap items-center justify-between gap-3">
          <p className="text-muted max-w-prose text-sm">
            Discovery shows the live banners in this order and moves on every six seconds.
            {live.length === 0 &&
              ' None are live, so Discovery shows its ten built-in cards until one is.'}
            {live.length > 0 &&
              live.length < 3 &&
              ' With fewer than three live, the carousel repeats them.'}
          </p>
          {canEdit && (
            <Button size="sm" variant="gold" onClick={() => setEditing(draftOf(null))}>
              <Plus className="mr-1.5 h-4 w-4" aria-hidden="true" />
              New banner
            </Button>
          )}
        </div>

        <ol className="divide-border border-border bg-surface overflow-hidden rounded-xl border">
          {banners.map((banner, index) => {
            const state = bannerState(banner);
            const tag = STATE_TAG[state];
            return (
              <li
                key={banner.id}
                className={`flex flex-wrap items-center gap-x-4 gap-y-2 p-3 ${editing?.id === banner.id ? 'bg-gold-soft/40' : ''}`}
              >
                <div className="relative h-16 w-28 shrink-0 overflow-hidden rounded-lg bg-[#172126]">
                  {banner.image_url && (
                    // eslint-disable-next-line @next/next/no-img-element -- a Storage or website URL
                    <img
                      src={banner.image_url}
                      alt=""
                      className="h-full w-full object-cover"
                      loading="lazy"
                    />
                  )}
                  <span
                    className="absolute bottom-1.5 left-1.5 h-2.5 w-2.5 rounded-full ring-2 ring-white"
                    style={{ background: banner.accent }}
                    aria-hidden="true"
                  />
                </div>
                <div className="min-w-[12rem] flex-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="truncate font-bold">{banner.title}</span>
                    <Tag size="sm" tone={tag.tone}>
                      {tag.label}
                    </Tag>
                  </div>
                  <p className="text-muted truncate text-xs">
                    {banner.category_ids.map(categoryLabel).join(' · ')}
                    {banner.starts_at && ` · from ${formatNairobi(banner.starts_at)}`}
                    {banner.ends_at && ` · until ${formatNairobi(banner.ends_at)}`}
                  </p>
                </div>
                {canEdit && (
                  <div className="flex shrink-0 items-center gap-1">
                    <Button
                      size="sm"
                      variant="ghost"
                      aria-label={`Move “${banner.title}” up`}
                      disabled={index === 0 || busy !== null}
                      onClick={() => move(index, -1)}
                    >
                      <ArrowUp className="h-4 w-4" aria-hidden="true" />
                    </Button>
                    <Button
                      size="sm"
                      variant="ghost"
                      aria-label={`Move “${banner.title}” down`}
                      disabled={index === banners.length - 1 || busy !== null}
                      onClick={() => move(index, 1)}
                    >
                      <ArrowDown className="h-4 w-4" aria-hidden="true" />
                    </Button>
                    <Switch
                      id={`banner-on-${banner.id}`}
                      label={banner.is_active ? 'On' : 'Off'}
                      checked={banner.is_active}
                      loading={busy === `toggle-${banner.id}`}
                      disabled={busy !== null && busy !== `toggle-${banner.id}`}
                      onCheckedChange={(next) => toggle(banner, next)}
                      className="mx-2"
                    />
                    <Button
                      size="sm"
                      variant="outline"
                      onClick={() => setEditing(draftOf(banner))}
                      aria-label={`Edit “${banner.title}”`}
                    >
                      <Pencil className="h-4 w-4" aria-hidden="true" />
                    </Button>
                    <Button
                      size="sm"
                      variant="ghost"
                      aria-label={`Delete “${banner.title}”`}
                      disabled={busy !== null}
                      onClick={() => remove(banner)}
                    >
                      <Trash2 className="h-4 w-4" aria-hidden="true" />
                    </Button>
                  </div>
                )}
              </li>
            );
          })}
          {banners.length === 0 && (
            <li className="text-muted p-6 text-sm">
              No banners yet. Discovery shows its ten built-in cards until one is added.
            </li>
          )}
        </ol>
        {!canEdit && (
          <p className="text-muted mt-3 text-xs">
            Changing banners needs full access to Featured slots (Growth, Finance or a super admin).
          </p>
        )}
      </section>

      <aside className="min-w-0">
        {editing ? (
          <BannerEditor
            key={editing.id ?? 'new'}
            initial={editing}
            onClose={() => setEditing(null)}
            onSaved={() => {
              setEditing(null);
              router.refresh();
            }}
          />
        ) : (
          <div className="xl:sticky xl:top-24">
            <h2 className="mb-3 text-sm font-extrabold">First card on Discovery</h2>
            {live[0] ? (
              <BannerPreview
                title={live[0].title}
                description={live[0].description}
                action={live[0].action_label}
                accent={live[0].accent}
                categoryId={live[0].category_ids[0]}
                imageUrl={live[0].image_url}
              />
            ) : (
              <p className="text-muted text-sm">No banner is live right now.</p>
            )}
          </div>
        )}
      </aside>
    </div>
  );
}

function BannerEditor({
  initial,
  onClose,
  onSaved,
}: {
  initial: Draft;
  onClose: () => void;
  onSaved: () => void;
}) {
  const { toast } = useToast();
  const [draft, setDraft] = React.useState(initial);
  const [error, setError] = React.useState('');
  const [uploading, setUploading] = React.useState(false);
  const [saving, setSaving] = React.useState(false);
  const fileRef = React.useRef<HTMLInputElement>(null);
  const set = <K extends keyof Draft>(key: K, value: Draft[K]) =>
    setDraft((current) => ({ ...current, [key]: value }));

  const imageUrl = draft.upload?.url ?? draft.current_image_url;

  const close = () => {
    if (draft.upload) void discardUpload(draft.upload.path);
    onClose();
  };

  const upload = async (file: File) => {
    const ext = BANNER_TYPES[file.type];
    if (!ext) return setError('Choose a JPG, PNG or WebP picture.');
    if (file.size > BANNER_MAX_BYTES) return setError('Choose a picture smaller than 5 MB.');
    setUploading(true);
    setError('');
    try {
      const path = `${crypto.randomUUID()}.${ext}`;
      const client = createClient();
      const { error: uploadError } = await client.storage
        .from(BANNER_BUCKET)
        .upload(path, file, { contentType: file.type, cacheControl: '31536000' });
      if (uploadError) return setError(uploadError.message);
      if (draft.upload) void discardUpload(draft.upload.path);
      set('upload', {
        path,
        url: client.storage.from(BANNER_BUCKET).getPublicUrl(path).data.publicUrl,
      });
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not upload the picture.');
    } finally {
      setUploading(false);
      if (fileRef.current) fileRef.current.value = '';
    }
  };

  const toggleCategory = (id: string) => {
    const chosen = draft.category_ids;
    if (chosen.includes(id))
      set(
        'category_ids',
        chosen.filter((c) => c !== id),
      );
    else if (chosen.length < LIMITS.categories) set('category_ids', [...chosen, id]);
  };

  const makeMain = (id: string) =>
    set('category_ids', [id, ...draft.category_ids.filter((c) => c !== id)]);

  const save = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!draft.category_ids.length) return setError('Choose at least one category.');
    if (!draft.id && !draft.upload) return setError('Upload a picture for the banner.');
    setSaving(true);
    setError('');
    const result = await saveBanner(draft.id, {
      title: draft.title,
      description: draft.description,
      action_label: draft.action_label,
      accent: draft.accent.toLowerCase(),
      category_ids: draft.category_ids,
      image_path: draft.upload?.path ?? null,
      is_active: draft.is_active,
      starts_at: fromNairobiInput(draft.starts_at),
      ends_at: fromNairobiInput(draft.ends_at),
    });
    setSaving(false);
    if (!result.ok) return setError(result.message ?? 'The banner could not be saved.');
    toast({ title: draft.id ? 'Banner saved' : 'Banner added', tone: 'success' });
    onSaved();
  };

  return (
    <form
      onSubmit={save}
      className="border-border bg-surface rounded-2xl border p-5 xl:sticky xl:top-24"
      aria-label={draft.id ? 'Edit banner' : 'New banner'}
    >
      <div className="mb-4 flex items-center justify-between gap-3">
        <h2 className="text-[1.0625rem] font-extrabold">
          {draft.id ? 'Edit banner' : 'New banner'}
        </h2>
        <Button type="button" size="sm" variant="ghost" onClick={close} aria-label="Close">
          <X className="h-4 w-4" aria-hidden="true" />
        </Button>
      </div>

      <p className="text-muted mb-2 text-xs font-semibold uppercase tracking-wide">Preview</p>
      <BannerPreview
        title={draft.title}
        description={draft.description}
        action={draft.action_label}
        accent={draft.accent}
        categoryId={draft.category_ids[0]}
        imageUrl={imageUrl}
      />

      <div className="mt-3 flex flex-wrap items-center gap-2">
        <input
          ref={fileRef}
          type="file"
          accept="image/jpeg,image/png,image/webp"
          className="sr-only"
          id="banner-picture"
          onChange={(e) => {
            const file = e.target.files?.[0];
            if (file) void upload(file);
          }}
        />
        <Button
          type="button"
          size="sm"
          variant="outline"
          disabled={uploading}
          onClick={() => fileRef.current?.click()}
        >
          <ImagePlus className="mr-1.5 h-4 w-4" aria-hidden="true" />
          {uploading ? 'Uploading…' : imageUrl ? 'Replace picture' : 'Upload picture'}
        </Button>
        <span className="text-muted text-xs">
          JPG, PNG or WebP, up to 5 MB. Wide pictures work best (about 1,750 × 1,000).
        </span>
      </div>

      <div className="mt-5 grid gap-4">
        <Input
          id="banner-title"
          label="Title"
          value={draft.title}
          maxLength={LIMITS.title}
          required
          hint={`${draft.title.length}/${LIMITS.title}`}
          onChange={(e) => set('title', e.target.value)}
        />
        <label className="grid gap-1.5 text-sm font-semibold">
          Description
          <textarea
            aria-label="Description"
            className="border-border-strong bg-surface min-h-[4.5rem] rounded-xl border px-3 py-2 text-sm font-normal"
            value={draft.description}
            maxLength={LIMITS.description}
            required
            onChange={(e) => set('description', e.target.value)}
          />
          <span className="text-muted text-xs font-normal">
            {draft.description.length}/{LIMITS.description}
          </span>
        </label>
        <Input
          id="banner-action"
          label="Button text"
          value={draft.action_label}
          maxLength={LIMITS.action}
          required
          hint={`${draft.action_label.length}/${LIMITS.action}`}
          onChange={(e) => set('action_label', e.target.value)}
        />

        <fieldset className="grid gap-2">
          <legend className="mb-1.5 text-sm font-semibold">Button colour</legend>
          <div className="flex flex-wrap items-center gap-2">
            {ACCENTS.map((accent) => (
              <button
                key={accent}
                type="button"
                className={`h-8 w-8 rounded-full ring-offset-2 ${draft.accent.toLowerCase() === accent ? 'ring-ink ring-2' : 'ring-border ring-1'}`}
                style={{ background: accent }}
                aria-label={`Colour ${accent}`}
                aria-pressed={draft.accent.toLowerCase() === accent}
                onClick={() => set('accent', accent)}
              />
            ))}
            <input
              type="color"
              aria-label="Another colour"
              className="h-8 w-10 cursor-pointer rounded border-0 bg-transparent p-0"
              value={/^#[0-9a-f]{6}$/i.test(draft.accent) ? draft.accent : '#ffc259'}
              onChange={(e) => set('accent', e.target.value)}
            />
            <span className="text-muted font-mono text-xs">{draft.accent}</span>
          </div>
        </fieldset>

        <fieldset>
          <legend className="mb-1 text-sm font-semibold">Categories</legend>
          <p className="text-muted mb-2 text-xs">
            Up to {LIMITS.categories}. The first is the one the card opens and names on its tag.
          </p>
          {draft.category_ids.length > 0 && (
            <ol className="mb-2 flex flex-wrap gap-1.5">
              {draft.category_ids.map((id, index) => (
                <li key={id}>
                  <button
                    type="button"
                    className={`rounded-full border px-2.5 py-1 text-xs font-semibold ${index === 0 ? 'border-gold bg-gold-soft text-gold-text' : 'border-border-strong'}`}
                    onClick={() => makeMain(id)}
                    title={
                      index === 0 ? 'Opens when the card is pressed' : 'Make this the main category'
                    }
                  >
                    {index === 0 ? 'Main: ' : ''}
                    {categoryLabel(id)}
                  </button>
                </li>
              ))}
            </ol>
          )}
          <div className="border-border grid max-h-48 gap-1 overflow-y-auto rounded-xl border p-2 sm:grid-cols-2">
            {DISCOVERY_CATEGORIES.map((category) => {
              const checked = draft.category_ids.includes(category.id);
              return (
                <label key={category.id} className="flex items-center gap-2 text-sm">
                  <input
                    type="checkbox"
                    checked={checked}
                    disabled={!checked && draft.category_ids.length >= LIMITS.categories}
                    onChange={() => toggleCategory(category.id)}
                  />
                  {category.label}
                </label>
              );
            })}
          </div>
        </fieldset>

        <fieldset className="grid gap-3 sm:grid-cols-2">
          <legend className="mb-1 text-sm font-semibold">Schedule (Nairobi time, optional)</legend>
          <label className="grid gap-1 text-sm">
            Starts
            <input
              type="datetime-local"
              className="border-border-strong bg-surface h-11 rounded-xl border px-3"
              aria-label="Starts"
              value={draft.starts_at}
              onChange={(e) => set('starts_at', e.target.value)}
            />
          </label>
          <label className="grid gap-1 text-sm">
            Ends
            <input
              type="datetime-local"
              className="border-border-strong bg-surface h-11 rounded-xl border px-3"
              aria-label="Ends"
              value={draft.ends_at}
              min={draft.starts_at || undefined}
              onChange={(e) => set('ends_at', e.target.value)}
            />
          </label>
        </fieldset>

        <Switch
          id="banner-active"
          label="Switched on"
          description={
            draft.is_active
              ? 'Shows on Discovery inside its dates.'
              : 'Kept here, not shown on Discovery.'
          }
          checked={draft.is_active}
          onCheckedChange={(next) => set('is_active', next)}
        />
      </div>

      {error && (
        <p role="alert" className="text-danger mt-4 text-sm font-semibold">
          {error}
        </p>
      )}

      <div className="mt-5 flex gap-2">
        <Button type="submit" variant="black" disabled={saving || uploading}>
          {saving ? 'Saving…' : draft.id ? 'Save banner' : 'Add banner'}
        </Button>
        <Button type="button" variant="outline" onClick={close}>
          Cancel
        </Button>
      </div>
    </form>
  );
}
