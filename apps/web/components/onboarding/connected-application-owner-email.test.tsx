import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it, vi } from 'vitest';

vi.mock('next/navigation', () => ({
  useRouter: () => ({ push: vi.fn(), replace: vi.fn(), refresh: vi.fn() }),
}));
vi.mock('@/lib/supabase/client', () => ({ createClient: () => ({ auth: {} }) }));
vi.mock('@/lib/supabase/protected-actor', () => ({ subscribeProtectedActor: () => () => {} }));
vi.mock('@/app/(customer)/sign-in/actions', () => ({ sendMerchantPasswordSetupLink: vi.fn() }));
vi.mock('@/app/(customer)/merchants/register/business-email-actions', () => ({
  requestBusinessEmailCode: vi.fn(),
  confirmBusinessEmailCode: vi.fn(),
}));

import { ConnectedApplication } from './connected-application';

const submitButton = (html: string) =>
  html.match(/<button[^>]*type="submit"[^>]*>Submit<\/button>/)?.[0] ?? '';
const disabled = /\sdisabled(?:="")?(?:\s|>)/;
const emailInput = (html: string) => html.match(/<input[^>]*type="email"[^>]*>/)?.[0] ?? '';

describe('email step for an owner adding another business', () => {
  it('is complete from the start with the sign-in email, which cannot be edited', () => {
    const html = renderToStaticMarkup(
      <ConnectedApplication
        actorId="user-1"
        emailOtpEnabled
        showDemo={false}
        prefill={{ business: { email: 'owner@example.com' } }}
        ownerEmail={{ login: 'owner@example.com', proven: null, differentEmail: true }}
      />,
    );
    expect(html).toContain('Email verified');
    expect(html).toContain('Use a different email address for this business?');
    expect(html).not.toContain('Verify your business email before continuing.');
    expect(submitButton(html)).not.toMatch(disabled);
    expect(emailInput(html)).toMatch(disabled);
    expect(emailInput(html)).toContain('value="owner@example.com"');
  });

  it('resumes a draft with a different email the owner already proved', () => {
    const html = renderToStaticMarkup(
      <ConnectedApplication
        actorId="user-1"
        emailOtpEnabled
        showDemo={false}
        prefill={{ business: { email: 'shop@example.com' } }}
        ownerEmail={{
          login: 'owner@example.com',
          proven: 'shop@example.com',
          differentEmail: true,
        }}
      />,
    );
    expect(html).toContain('Email verified');
    expect(html).toMatch(/type="checkbox"[^>]*checked/);
    expect(emailInput(html)).not.toMatch(disabled);
    expect(submitButton(html)).not.toMatch(disabled);
  });

  it('asks for a code when the different email has not been proved', () => {
    const html = renderToStaticMarkup(
      <ConnectedApplication
        actorId="user-1"
        emailOtpEnabled
        showDemo={false}
        prefill={{ business: { email: 'shop@example.com' } }}
        ownerEmail={{ login: 'owner@example.com', proven: null, differentEmail: true }}
      />,
    );
    expect(html).not.toContain('Email verified');
    expect(html).toContain('Verify email');
    expect(submitButton(html)).toMatch(disabled);
  });

  it('leaves a first-time applicant with the ordinary email step', () => {
    const html = renderToStaticMarkup(
      <ConnectedApplication
        actorId="user-1"
        emailOtpEnabled
        showDemo={false}
        prefill={{ business: { email: 'owner@example.com' } }}
      />,
    );
    expect(html).not.toContain('Email verified');
    expect(html).not.toContain('Use a different email address');
    expect(html).toContain('Verify your business email before continuing.');
    expect(submitButton(html)).toMatch(disabled);
    expect(emailInput(html)).not.toMatch(disabled);
  });
});
