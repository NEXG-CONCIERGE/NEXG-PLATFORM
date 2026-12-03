import Link from 'next/link';

/** One open item from rpc_merchant_setup_todo (fn_merchant_go_live_missing). */
export interface SetupTodoItem {
  key: string;
  label: string;
  who: 'merchant' | 'nexg' | string;
  count?: number;
}

/* Where the merchant does each item. NexG's own items have no link. */
const HREF: Record<string, string> = {
  onboarding_details: '/merchant/documents#onboarding-details',
  agreement_details: '/merchant/documents#agreement',
  agreement: '/merchant/documents#agreement',
  dpa: '/merchant/documents#dpa',
  documents: '/merchant/documents#documents-list',
  branch: '/merchant/business?tab=locations',
  branch_pin: '/merchant/stores',
  hours: '/merchant/hours',
  catalogue: '/merchant/offerings',
  payout: '/merchant/money/payouts',
};

const ACTION: Record<string, string> = {
  onboarding_details: 'Fill in',
  agreement_details: 'Add details',
  agreement: 'Read and accept',
  dpa: 'Read and accept',
  documents: 'Upload',
  branch: 'Add location',
  branch_pin: 'Pin on map',
  hours: 'Set hours',
  catalogue: 'Add',
  payout: 'Add payout',
};

/**
 * For a shop that is already live: what keeps it off the apps' map and
 * "Near you" (it is still listed), or shows it as always open. Shown only
 * while something is open.
 */
export function LiveGaps({ items }: { items: SetupTodoItem[] }) {
  if (items.length === 0) return null;
  return (
    <section
      aria-labelledby="live-gaps-title"
      className="border-gold bg-surface mx-4 mt-6 rounded-2xl border-2 p-5 sm:mx-6 lg:mx-8"
    >
      <h2 id="live-gaps-title" className="text-lg font-extrabold tracking-tight">
        Finish your location and hours
      </h2>
      <p className="text-muted mt-1 text-sm font-semibold leading-[1.6]">
        Customers can already find your shop in the NexG apps. Your exact pin puts you on the map
        and in &ldquo;Near you&rdquo;, and riders are sent to it. Without opening hours your shop
        shows as open at all times.
      </p>
      <ol className="mt-4 space-y-2">
        {items.map((item, index) => (
          <li
            key={item.key}
            className="border-border flex items-center justify-between gap-3 rounded-xl border px-4 py-3"
          >
            <span className="text-sm font-bold">
              {index + 1}. {item.label}
            </span>
            {HREF[item.key] ? (
              <Link
                href={HREF[item.key]!}
                className="bg-gold text-ink shrink-0 rounded-full px-4 py-2 text-xs font-extrabold"
              >
                {ACTION[item.key] ?? 'Open'}
              </Link>
            ) : null}
          </li>
        ))}
      </ol>
    </section>
  );
}

/**
 * The merchant's one checklist before going live (owner, 3 Dec 2026): the
 * merchant does every step here, in its portal; then NexG checks the
 * documents, signs the merchant agreement and the DPA and approves, and the
 * business goes live. Recommended steps (what you sell, payout details) are
 * listed too but do not hold going live.
 */
export function SetupTodo({
  items,
  recommended = [],
}: {
  items: SetupTodoItem[];
  recommended?: SetupTodoItem[];
}) {
  if (items.length === 0) return null;
  const yours = [...items.filter((i) => i.who === 'merchant'), ...recommended];
  const ours = items.filter((i) => i.who !== 'merchant');
  const waiting = items.every((i) => i.who !== 'merchant');
  return (
    <section
      aria-labelledby="setup-todo-title"
      className="border-gold bg-surface mx-4 mt-6 rounded-2xl border-2 p-5 sm:mx-6 lg:mx-8"
    >
      <h2 id="setup-todo-title" className="text-lg font-extrabold tracking-tight">
        {waiting ? 'All done on your side' : 'Finish setting up to go live'}
      </h2>
      <p className="text-muted mt-1 text-sm font-semibold leading-[1.6]">
        {waiting
          ? 'NexG now checks your documents, signs your merchant agreement and data processing agreement, and approves you. You go live as soon as that is done, and we email you the signed copies.'
          : 'Do these here, in any order. Each step saves on its own. When they are done, NexG checks your documents, signs your merchant agreement and data processing agreement, and approves you, and your business goes live.'}
      </p>
      {yours.length > 0 ? (
        <ol className="mt-4 space-y-2">
          {yours.map((item, index) => (
            <li
              key={item.key}
              className="border-border flex items-center justify-between gap-3 rounded-xl border px-4 py-3"
            >
              <span className="text-sm font-bold">
                {index + 1}. {item.label}
                {item.count ? (
                  <span className="text-muted font-semibold"> · {item.count} to do</span>
                ) : null}
                {recommended.includes(item) ? (
                  <span className="text-muted font-semibold"> · recommended</span>
                ) : null}
              </span>
              {HREF[item.key] ? (
                <Link
                  href={HREF[item.key]!}
                  className="bg-gold text-ink shrink-0 rounded-full px-4 py-2 text-xs font-extrabold"
                >
                  {ACTION[item.key] ?? 'Open'}
                </Link>
              ) : null}
            </li>
          ))}
        </ol>
      ) : null}
      {ours.length > 0 ? (
        <ul className="text-muted mt-3 space-y-1 text-sm font-semibold">
          {ours.map((item) => (
            <li key={item.key}>
              Then NexG: {item.label}
              {item.count ? ` (${item.count})` : ''}
            </li>
          ))}
          <li>Then NexG: approves you, and your business goes live</li>
        </ul>
      ) : null}
    </section>
  );
}
