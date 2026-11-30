import { describe, expect, it } from 'vitest';
import {
  requestMerchantEmailCode,
  resendMerchantEmailCode,
  verifyMerchantEmailCode,
} from './merchant-email-otp';

type Auth = Parameters<typeof requestMerchantEmailCode>[0];

function applicant() {
  let user = {
    id: 'original-owner',
    is_anonymous: true,
    email: '',
    new_email: '',
    email_confirmed_at: '',
  };
  let deliveries = 0;
  const updatedEmails: string[] = [];
  const auth = {
    getUser: async () => ({ data: { user: { ...user } }, error: null }),
    updateUser: async ({ email }: { email: string }) => {
      user = { ...user, new_email: email };
      deliveries++;
      updatedEmails.push(email);
      return { data: { user: { ...user } }, error: null };
    },
    verifyOtp: async ({ token }: { token: string }) => {
      if (token !== '246810' && token !== '11223344')
        return { data: { user: null }, error: { status: 403 } };
      user = {
        ...user,
        email: user.new_email,
        new_email: '',
        is_anonymous: false,
        email_confirmed_at: '2026-11-02T12:00:00Z',
      };
      return { data: { user: { ...user } }, error: null };
    },
    refreshSession: async () => ({ data: { user: { ...user } }, error: null }),
  } as unknown as Auth;
  return {
    auth,
    current: () => user,
    deliveries: () => deliveries,
    updatedEmails: () => updatedEmails,
  };
}

describe('merchant email verification', () => {
  it('verifies the original applicant instead of replacing the application owner', async () => {
    const a = applicant();
    expect(await requestMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com')).toBe(
      'sent',
    );
    await verifyMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com', '246810');
    expect(a.current()).toMatchObject({
      id: 'original-owner',
      email: 'owner@example.com',
      is_anonymous: false,
      email_confirmed_at: '2026-11-02T12:00:00Z',
    });
  });

  it('accepts an eight-digit Auth code without changing applicant ownership', async () => {
    const a = applicant();
    await requestMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com');
    await verifyMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com', '11223344');
    expect(a.current()).toMatchObject({
      id: 'original-owner',
      email: 'owner@example.com',
      is_anonymous: false,
      email_confirmed_at: '2026-11-02T12:00:00Z',
    });
  });

  it('rejects code lengths other than six or eight digits before calling Auth', async () => {
    const a = applicant();
    await requestMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com');
    await expect(
      verifyMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com', '1234567'),
    ).rejects.toThrow('6- or 8-digit');
    expect(a.current()).toMatchObject({ id: 'original-owner', is_anonymous: true, email: '' });
  });

  it('reissues the pending email change only when resend is explicitly requested', async () => {
    const a = applicant();
    expect(await requestMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com')).toBe(
      'sent',
    );
    expect(await requestMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com')).toBe(
      'pending',
    );
    expect(a.deliveries()).toBe(1);
    await resendMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com');
    expect(a.deliveries()).toBe(2);
    expect(a.updatedEmails()).toEqual(['owner@example.com', 'owner@example.com']);
  });

  it('keeps the applicant unverified when a code is wrong', async () => {
    const a = applicant();
    await requestMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com');
    await expect(
      verifyMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com', '999999'),
    ).rejects.toThrow('invalid or has expired');
    expect(a.current()).toMatchObject({ id: 'original-owner', is_anonymous: true, email: '' });
  });

  it('never changes the login email of a signed-in account', async () => {
    const a = applicant();
    let changed = 0;
    const signedIn = {
      ...a.auth,
      getUser: async () => ({
        data: {
          user: {
            id: 'staff-member',
            is_anonymous: false,
            email: 'anita@nexgapp.com',
            email_confirmed_at: '2026-10-27T13:24:50Z',
          },
        },
        error: null,
      }),
      updateUser: async () => {
        changed++;
        return { data: { user: null }, error: null };
      },
    } as unknown as Auth;
    await expect(
      requestMerchantEmailCode(signedIn, 'staff-member', 'merchant@example.com'),
    ).rejects.toThrow('You are signed in as anita@nexgapp.com');
    await expect(
      resendMerchantEmailCode(signedIn, 'staff-member', 'merchant@example.com'),
    ).rejects.toThrow('keeps its own email');
    await expect(
      requestMerchantEmailCode(signedIn, 'staff-member', 'Anita@nexgapp.com'),
    ).rejects.toThrow('NexG staff logins');
    expect(changed).toBe(0);
  });

  it('refuses a nexgapp.com business email before asking Auth', async () => {
    const a = applicant();
    await expect(
      requestMerchantEmailCode(a.auth, 'original-owner', 'Someone@NexgApp.com'),
    ).rejects.toThrow('NexG staff logins');
    expect(a.deliveries()).toBe(0);
  });

  it('says when the email already belongs to another account', async () => {
    const a = applicant();
    const taken = {
      ...a.auth,
      updateUser: async () => ({
        data: { user: null },
        error: { status: 422, code: 'email_exists' },
      }),
    } as unknown as Auth;
    await expect(
      requestMerchantEmailCode(taken, 'original-owner', 'owner@example.com'),
    ).rejects.toThrow('already has a NexG account');
  });

  it('refuses to send a code after the browser session changes owner', async () => {
    const a = applicant();
    await expect(
      requestMerchantEmailCode(a.auth, 'another-owner', 'owner@example.com'),
    ).rejects.toThrow('session has changed');
    expect(a.current()).toMatchObject({ id: 'original-owner', new_email: '', is_anonymous: true });
  });

  it('refuses a verification tied to a different email', async () => {
    const a = applicant();
    await requestMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com');
    await expect(
      verifyMerchantEmailCode(a.auth, 'original-owner', 'other@example.com', '246810'),
    ).rejects.toThrow('request has changed');
    expect(a.current()).toMatchObject({ is_anonymous: true, new_email: 'owner@example.com' });
  });

  it('keeps a verified applicant on the email they verified', async () => {
    const a = applicant();
    await requestMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com');
    await verifyMerchantEmailCode(a.auth, 'original-owner', 'owner@example.com', '246810');

    await expect(
      requestMerchantEmailCode(a.auth, 'original-owner', 'new-owner@example.com'),
    ).rejects.toThrow('You are signed in as owner@example.com');
    expect(a.current()).toMatchObject({
      id: 'original-owner',
      email: 'owner@example.com',
      is_anonymous: false,
    });
  });
});
