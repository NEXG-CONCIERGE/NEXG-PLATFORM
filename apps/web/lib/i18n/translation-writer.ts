import 'server-only';

import { createClient } from '@supabase/supabase-js';

/*
 * The one client that stores machine translations.
 *
 * Site text is written by NexG's server after our translation provider has
 * answered, never with the public key, so rpc_translations_put is for the
 * service role (migration 20270381000100). This client calls that function
 * and nothing else.
 *
 * Returns null when the server key is not configured: the site then stays in
 * English, as it does without a translation provider.
 */
export type TranslationRows = { key: string; source: string; translated: string }[];

export function translationWriter():
  | ((locale: string, rows: TranslationRows) => Promise<void>)
  | null {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) return null;
  const client = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: (input, init) => fetch(input, { ...init, cache: 'no-store' }) },
  });
  return async (locale, rows) => {
    const { error } = await client.rpc(
      'rpc_translations_put' as never,
      {
        p_locale: locale,
        p_rows: rows,
      } as never,
    );
    if (error) throw new Error(error.message);
  };
}
