import * as React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it, vi } from 'vitest';

vi.mock('next/navigation', () => ({
  useRouter: () => ({ refresh: vi.fn(), push: vi.fn(), replace: vi.fn() }),
}));

import { seedBusiness } from './model';
import { ProfileView } from './views';

/** The Business → Profile card as a live, read-only (or location-scoped) workspace draws it. */
function render(
  extra: Partial<React.ComponentProps<typeof ProfileView>>,
  description = 'Same-day dry cleaning.',
) {
  const data = seedBusiness();
  data.profile.description = 'Same-day dry cleaning.';
  return renderToStaticMarkup(
    <ProfileView
      data={data}
      readOnly
      live
      draft={{ ...data.profile, description }}
      onChange={vi.fn()}
      onSave={vi.fn()}
      onCancel={vi.fn()}
      request={vi.fn()}
      preview={vi.fn()}
      message={vi.fn()}
      {...extra}
    />,
  );
}
const textarea = (html: string) =>
  html.match(/<textarea[^>]*aria-label="Short description"[^>]*>/)![0];

describe('Business profile short description (live business)', () => {
  it('stays locked without a live save (a cashier, or no permission)', () => {
    expect(textarea(render({}))).toContain('disabled');
  });

  it('is editable for an owner or manager, even when the rest of the page is read-only', () => {
    const html = render({ onDescription: vi.fn(), saving: false });
    expect(textarea(html)).not.toContain('disabled');
    expect(textarea(html)).toContain('maxLength="160"');
    expect(html).not.toContain('Save description');
  });

  it('offers Save and Cancel once the text changes, and locks while saving', () => {
    const changed = render({ onDescription: vi.fn(), saving: false }, 'Wash and fold.');
    expect(changed).toContain('Save description');
    expect(changed).toContain('Cancel');
    const saving = render({ onDescription: vi.fn(), saving: true }, 'Wash and fold.');
    expect(textarea(saving)).toContain('disabled');
    expect(saving).toContain('Saving…');
  });
});
