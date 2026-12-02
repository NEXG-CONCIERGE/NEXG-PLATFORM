# Stress test, December 2026

_Run on 2 December 2026 against a throwaway copy on a local machine, never against production.
No traffic was sent to nexgapp.com, control.nexgapp.com, api.nexgapp.com or the production
Supabase project, and nothing in production was changed. Read with
[`docs/scaling-plan.md`](scaling-plan.md), which has the earlier audit and the 1 December
slowdown diagnosis._

## The answer in five lines

1. **Today NexG holds about 100–150 Supabase requests a minute comfortably.** That is roughly
   **25–40 shoppers browsing at the same moment**, or a few thousand visits spread over a day.
   Normal traffic is about 13 a minute, so there is room for everyday use but not for a burst.
2. **It stalls at about 200–600 Supabase requests a minute**, which is roughly **50–100 people
   arriving at once** (a shared link, a promotion, staff and merchants all opening their
   dashboards). The copy broke in the same band, and in the same way, as production did on
   1 December.
3. **What breaks first is the database server, not the website.** Pages that don't touch the
   database (homepage, categories, the Discovery shell) still answered in about 0.1 s at
   1,500 requests a minute while everything that reads the database was failing.
4. **Inside the database the first things to fail are:** the scheduled jobs ("job startup
   timeout"), the PostgREST connection pool (10 connections, "timed out acquiring connection"),
   then the heaviest reads: the merchant portal home (`fn_partner_home`), the store list
   (`merchant_public`), search, cart quote and order placement.
5. **Recommended order:** move to Supabase Pro + Small compute (about $30–40 a month), cut the
   background jobs and cache the public store reads (free, code), then fix the portal and
   console page loads. Moving the database to our own VPS is not the first step (see
   [Supabase Pro or our own VPS](#supabase-pro-or-our-own-vps)).

## Production confirmed it on 2 December

Read-only checks by the gate session on production (no load sent) found three more stalls
on 2 December, at 11:10, 11:15 and 11:42 UTC, each at **227–282 requests a minute**, inside the
band this test predicted. Each time:

- PostgREST statement timeouts and 500s on the merchant dashboard views (`merchant_home_v`,
  `merchant_orders_v`, `merchant_setup_progress_v`, `merchant_attention_v`,
  `merchant_branch_live_v`, `merchant_week_money_v`), on `property_public` and on
  `rpc_coverage_lookup`;
- pg_cron "job startup timeout" on dispatch-advance, native-push-dispatch and review-rider-demo;
- **each burst came while a new merchant was using the dashboard.**

Production's cumulative statement statistics put `merchant_setup_progress_v` at 708 ms mean
(max 5 s), `merchant_attention_v` at 366 ms (max 5.8 s) and one per-merchant RPC at 573 ms
(max 7.4 s). `merchant_public` has the largest total time of all statements (5,356 calls, 215 s).

Two corrections to this report from those numbers:

- **One merchant on the dashboard is enough to tip Nano over.** That moves fix 5 (fewer
  database calls per portal page) up next to fix 2 in practice.
- **The scheduled jobs are cheaper in production than on the copy.** review-rider-demo averages
  about 22 ms a run in production, not 1.3 s. The jobs still fail first when the server is full,
  and the sub-minute ones still open a connection every few seconds, but on a healthy Nano server
  they are a smaller share than the idle-copy figures above suggest.

## What was tested

**The copy.** A fresh local Supabase stack built from `main` at `c1eac76e` with all 567
migrations, its seeds and the scheduled jobs running (38 jobs, including dispatch every 10 s
and the rider-review demo every 5 s). The website, console and public API ran as production
builds (`next build` + `next start`) against it. Card and M-Pesa payments were not called;
orders were placed as "M-Pesa, pending", as a real checkout does before the phone prompt.

**Data.** Invented, all on `*.load.invalid` addresses:

| | Seeded | Production today |
| --- | --- | --- |
| Live merchants | 415 (each with 40 items, 16,011 in all) | about 20 live of 39 |
| Stay properties / units | 160 / 389 | 22 properties |
| Customer accounts | 5,000 | — |
| Orders | 1,023 placed through the real checkout function | 9 |

Two catalogue sizes were tested: **"growth"** (400 merchants and 155 stays visible) and
**"today"** (25 merchants and 25 stays visible, close to production).

**Journeys and their share of the traffic** (one "request" = one page or one call a browser or
API client makes):

| Share | Journey |
| --- | --- |
| 35% | Website pages: homepage, /categories, /merchants, /stays, a stay page, the Discovery page, /account |
| 24% | Discovery in the browser: a store page, the store list, search (these read Supabase directly) |
| 9% | Sign-in, cart quote, place order |
| 3% | Merchant portal (/merchant, signed in as a merchant) |
| 12% | Public API: merchant list, one merchant, zones, delivery check (keyless) |
| 4% | Console: dashboard, merchants, orders (signed in as staff) |

**Steps.** Each step held a fixed rate for 2 minutes: 50, 200, 600, 1,500 and 3,000 requests a
minute. For each step we recorded median (p50) and slow-end (p95) response times, error rates,
the number of requests that reached Supabase's gateway, PostgREST pool errors, the slowest
database statements and every scheduled-job failure.

## Results

### Overall, per step

"Supabase requests" is what reached Supabase's gateway. It is the same measure as the
1 December production evidence (normal 13 a minute; stalls after 200–600).

| Catalogue | Requests a minute sent | Supabase requests a minute | Median | p95 | Failed |
| --- | --- | --- | --- | --- | --- |
| today | 50 | ~100 | 1.2 s | 14.8 s | 7% |
| today | 200 | ~360 | 7.4 s | 22.4 s | 25% |
| today | 600 | ~460 | 3.5 s | 30 s (timeout) | 73% |
| today | 1,500 | ~640 | 9.5 s | 30 s | 69% |
| growth | 50 | ~120 | 1.3 s | 11.8 s | 11% |
| growth | 200 | ~365 | 10.8 s | 26.8 s | 48% |
| growth | 600 | ~610 | 12.4 s | 30 s | 75% |
| growth | 1,500 | ~670 | 11.6 s | 30 s | 71% |
| growth | 3,000 | ~520 | 27.9 s | 30 s | 99.5% |

What the table says:

- **The ceiling is about 450–650 Supabase requests a minute.** Past that, more traffic does not
  get more work done; it only gets refused (gateway timeouts, connections dropped).
- **Trouble starts well before the ceiling**, between 100 and 360 a minute: answers stretch to
  10–20 s and 25–50% fail.
- **The catalogue size matters less than expected** for the overall limit (today-sized and
  growth-sized broke at the same rate), but it matters a lot for single pages (see
  [the store list](#2-the-store-list-gets-slower-with-every-merchant)).
- At 3,000 a minute the single local Next.js server also saturated. On Vercel that part spreads
  over many servers, so it is not a limit in production.

### Per journey (today-sized catalogue)

| Journey | 50 a minute: median / p95 / failed | 200 a minute: median / p95 / failed |
| --- | --- | --- |
| Homepage | 0.1 s / 2.9 s / 0% | 0.1 s / 0.2 s / 0% |
| /categories | 0.06 s / 0.2 s / 0% | 0.07 s / 0.2 s / 0% |
| Discovery page (shell) | 0.07 s / 0.2 s / 0% | 0.05 s / 0.4 s / 0% |
| /merchants | 1.1 s / 1.6 s / 0% | 6.5 s / 10.8 s / 14% |
| /stays | 0.7 s / 5.1 s / 0% | 8.9 s / 19.7 s / 0% |
| A stay page | 1.8 s / 1.8 s / 0% | 10.7 s / 20.5 s / 15% |
| Store page (Discovery) | 2.4 s / 12.1 s / 17% | 10.4 s / 17.4 s / 24% |
| Store list (Discovery) | 2.2 s / 4.5 s / 14% | 5.3 s / 13.6 s / 96% |
| Search (Discovery) | 1.0 s / 2.1 s / 0% | 9.0 s / 18.8 s / 21% |
| Sign-in | 1.2 s / 3.0 s / 0% | 5.7 s / 10.2 s / 0% |
| Cart quote | 4.2 s / 13.6 s / 13% | 10.4 s / 19.9 s / 40% |
| Place order | 2.1 s / 6.4 s / 0% | 11.4 s / 18.6 s / 67% |
| /account | 10.3 s / — / 0% | 17.0 s / 22.4 s / 0% |
| Merchant portal home | 18.1 s / 24.5 s / 67% | 28.6 s / 30 s / 100% |
| API merchant list | 0.8 s / 7.9 s / 0% | 9.9 s / 13.3 s / 23% |
| API one merchant | 1.2 s / 1.2 s / 0% | 12.2 s / 30 s / 56% |
| API delivery check | 3.4 s / 11.3 s / 25% | 8.5 s / 16.1 s / 38% |
| Console dashboard | 14.8 s / — / 0% | 20.1 s / 30 s / 17% |
| Console orders | 21.5 s / — / 0% | 27.8 s / 30 s / 25% |

The absolute times are slower than production would be, because the test machine was shared
(see [How far to trust the numbers](#how-far-to-trust-the-numbers)). The order of the rows is
what matters: the merchant portal, the console, checkout and the Discovery reads are the heavy
journeys; pages that are cached on the web server are nearly free.

## What breaks first, in order

### 1. The database server runs out of room, and the scheduled jobs go first

At ~360 Supabase requests a minute the copy showed exactly what production logged on
1 December:

- pg_cron **"job startup timeout"** on minute-tick, finance-projections, dispatch-zone-health,
  stay-payments-expire, review-rider-demo and native-push-dispatch;
- jobs that normally take milliseconds running 10–22 s (`cron_fin_rebuild` 22 s);
- PostgREST **"timed out acquiring connection from connection pool"** (15–21 times per
  2-minute step), because all 10 of its connections were busy with slow queries.

**The background jobs are expensive even with no visitors.** With no traffic at all, the jobs
used about 96 seconds of database time every 72 seconds on the copy — more than one full
processor:

| Job (schedule) | Time per run, idle copy | Production on 1 Dec, healthy |
| --- | --- | --- |
| `cron_review_rider_demo` (every 5 s since 0379) | 1.3 s | 47 ms (then every 15 s) |
| `dispatch.cron_advance_tick` (every 10 s) | 1.9 s | 38 ms |
| `cron_native_push_dispatch` (every 5 s) | 0.2 s | 7 ms |
| `cron_minute_tick` (every minute) | 4.6 s | — |
| `cron_expire_unpaid_mpesa_orders` | 35 s with ~1,000 unpaid test orders | — |
| `cron_fin_rebuild` | 3.8 s idle, 22 s under load | 350 ms mean (finance-projections) |

Production runs these 10–40× faster per call than this machine, but the proportion is the
point: on a small shared server, a job that runs every 5 or 10 seconds takes a fixed slice of
the processor whether or not anyone is using the site, and each run opens a new connection.
Pausing all jobs gave more throughput in one run (gateway requests up from ~460 to ~950 a
minute at 600 a minute sent) but not in an interleaved repeat, so on this machine the saving
could not be measured cleanly under load. The idle cost above is measured.

Two more things to watch:
- `cron_expire_unpaid_mpesa_orders` took **35 s** once ~1,000 unpaid orders existed (every
  load-test checkout leaves one). Abandoned checkouts will build up the same way in production.
- The **database used 340–550 MB of memory** during the runs on its own. The production Nano
  server has 0.5 GB for the database _and_ PostgREST, Auth, Storage and Realtime together.

### 2. The store list gets slower with every merchant

`merchant_public` (the view behind Discovery's store list, store pages, search and the public
API) works out today's opening hours by calling `fn_merchant_effective_hours` **three times per
merchant** (opens, closes, closed), plus the delivery zone. Measured on the copy:

| Read | 413 live merchants |
| --- | --- |
| All columns, all merchants (Discovery's "all stores", `select=*`) | **31–36 s** |
| Opening hours alone, all merchants | 4.7 s (≈12 ms per merchant per call) |
| First 24 by featured/name | 0.6 s |
| One merchant (store page) | 0.05 s idle, 0.5 s mean under load |
| API list page (no hours columns) | 0.09 s |

Discovery's store list also asks for an exact count (`Prefer: count=exact`). With 413
merchants that read failed on its own: anonymous reads stop after a few seconds (statement
timeout), so the store list and search returned 500 even at 50 requests a minute. With today's
~20 merchants it is about 0.7 s, so this is the **next wall as merchants are added, around
100–200 live merchants**, earlier than the 300–500 the scaling plan estimated.

### 3. Signed-in dashboards are the heaviest pages

The merchant portal home and the console were the slowest journeys even at 50 a minute, and
they failed first as load rose. The statements that cost the most under load:

| Statement | Calls (3 min, 100 a minute) | Mean |
| --- | --- | --- |
| `fn_partner_home()` (merchant portal home) | 12 | 2.9 s |
| `merchant_user` role check (per portal request) | 12 | 2.7 s |
| `rpc_order_quote_web` | 2–9 | 2.5–5.0 s |
| `rpc_my_staff_session` (console, every page) | 19 | 0.9 s |
| console rider list with exact count | 9 | 1.7 s |
| console document queue with exact count | 11 | 1.1 s |
| `rpc_audit_recent` (console dashboard) | 11 | 1.3 s |

Each portal or console page makes many of these calls. On 1 December the first stall started
with 245 console staff checks in one minute; this test shows why a few signed-in staff or
merchants count for as much as dozens of shoppers.

### 4. Checkout is heavy

Placing an order through `rpc_order_place_web` took about **1.5 s per order** even when run
directly in the database with nothing else happening (1,000 orders took 25 minutes to seed),
and the cart quote 0.2–2 s. Under load, order placement hit the 8-second limit for signed-in
users and failed 67% of the time at 200 a minute. A promotion that brings many checkouts at
once will feel this first.

### 5. The public API queues on one row

Every keyless API call first spends a token from a rate-limit bucket in the database
(`fn_api_request_spend`). Production does not set `API_TRUSTED_PROXY_IP_HEADER`, so **all
keyless callers share one bucket of 120 requests a minute** and every call locks the same row.
Under load that call averaged 0.4–0.7 s and peaked at 4.4 s; when it timed out the API
answered 503 "The rate limit could not be checked". In production, Vercel's CDN caches keyless
catalogue answers for 60 s (`s-maxage=60`), which hides much of this; the test had no CDN, so
API numbers here are worse than production's.

### 6. Pages that hide database errors

- A stay page shows **"not found" (404)** when the database is slow, because
  `apps/web/app/(customer)/stays/[slug]/page.tsx` ignores the read's error. Under load 11–71 of
  the stay pages per step were 404s. Search engines treat that as "this page is gone".
- `/account` and the merchant portal **send signed-in people to the sign-in page** when the
  session check times out, so a slow minute looks like being logged out.

## Ranked fixes

| # | Fix | Cost | Who / how | What it buys |
| --- | --- | --- | --- | --- |
| 1 | **Supabase Pro + Small compute** | ~$25 Pro (includes $10 compute credit) + $15 Small ≈ **$30–40 a month** | Owner, dashboard; a short restart | 4× memory (2 GB), 90 connections instead of 60, daily backups (none today), no pausing. Estimated 2–3× today's ceiling (see below). |
| 2 | **Cut background work**: the fast-tick migration already written on `claude/db-slowdowns-fast-tick` (one connection a minute for the 5/10-second jobs); review-rider-demo back to 15 s or off outside demos; finance projections every 10 min or on a ledger watermark; fraud sweep every 15 min; check why expiring unpaid M-Pesa orders scans so long | Free | Migrations through the gate | Frees the fixed slice of the processor the jobs take with no users, and removes ~20 new connections a minute. Biggest gain on Nano. |
| 3 | **Cache the public store reads** (store list, store page, search) for 60 s at Vercel's edge instead of every browser reading Supabase directly, the way the homepage and /categories already are | Free | Code (Discovery provider + a cached route) | Cached pages held 1,500 a minute with 0% errors in this test while database-backed ones failed. A traffic burst then costs the database about the same as one visitor. |
| 4 | **Make `merchant_public` cheaper**: call the hours function once per merchant instead of three times (one lateral call), drop Discovery's exact count and `select=*`, later keep "open today" in a small table the minute job refreshes | Free | Migration through the gate + code | 3× cheaper store list straight away; removes the 100–200-merchant wall. |
| 5 | **Fewer database calls per portal and console page**: check the staff session and merchant role once per request, not once per call; slim `fn_partner_home`; drop exact counts on console lists | Free | Code (some SQL through the gate) | Merchants and staff stop being the trigger of a stall, as on 1 December. |
| 6 | **Look at checkout's cost** (`rpc_order_place_web` ~1.5 s per order, quote 0.2–2 s) | Free | Profiling + migration through the gate | A promotion's checkouts stop timing out at 8 s. |
| 7 | **Set `API_TRUSTED_PROXY_IP_HEADER`** on the nexg-api Vercel project to Vercel's client-address header (for example `x-real-ip`; check which one Vercel sends) | Free | Vercel setting | Each keyless caller gets its own bucket instead of all sharing one row and 120 a minute. |
| 8 | **Show errors as errors**: stay page and account/portal checks should show "try again" on a database error, not 404 or sign-in | Free | Small code change | Guests and Google don't see working pages as gone during a slow minute. |
| 9 | Vercel Pro | $20 a month per member | Owner | Hobby is for non-commercial use. Not the bottleneck in this test. |

## Today vs Pro + Small: what each would hold

These are estimates from this test and the 1 December evidence, not measurements of the real
servers. Supabase lists Nano (Free), Micro, Small and Medium all as **shared CPU**; the
difference up to Medium is mostly memory and connection limits.

| | Free / Nano (today) | Pro + Small | Pro + Small, with fixes 2–5 |
| --- | --- | --- | --- |
| Memory | 0.5 GB for everything | 2 GB | 2 GB |
| Direct connections | 60 | 90 | 90 |
| Comfortable Supabase requests a minute | ~100–150 | ~300–450 (estimate) | ~1,000+ (estimate; cached store reads stop counting) |
| Stalls at | ~200–600 (1 Dec and this test) | ~600–1,200 (estimate) | several thousand |
| Shoppers at the same moment | ~25–40 comfortable, ~50–100 stalls | ~75–110 comfortable | several hundred |
| Backups | none | daily | daily |

Why the Small estimate is only 2–3× and not more: the CPU is still shared, so jobs that tick
every few seconds and heavy dashboard queries still compete for it. The memory jump matters
because the database alone used 340–550 MB on the copy, more than Nano has for all services
together; once it fits in memory, reads stop waiting for the disk. **Check this before
deciding:** the Supabase dashboard → NexgApp → Observability → Database charts for 1 December
06:10–06:30 and 08:50–09:15 UTC. If memory and swap were full, Small fixes most of it. If CPU
was full and memory was not, the free fixes (2–5) matter more than the upgrade.

## Supabase Pro or our own VPS

| | Supabase Pro + Small | Database on our own VPS |
| --- | --- | --- |
| Monthly cost | ~$30–40 | ~$15–40 for a 4–8 GB VPS, plus our time |
| Processor | shared | usually dedicated or better-shared cores, so more raw capacity per dollar |
| What we run ourselves | nothing new | Postgres, PostgREST, Auth, Storage, Realtime, pg_cron, Vault, backups, upgrades, security patches, monitoring, failover |
| Switching | a dashboard change, reversible | a migration of the database, every sign-in account, stored files and secrets; downtime; every app's settings change |
| Risk | low | a missed backup or a full disk is ours to find; the current VPS already runs nginx and Docker apps |

**Recommendation:** Pro + Small now, together with fixes 2–5. They are cheaper in time than a
move and they reduce load wherever the database lives. Look at a VPS again only if, after the
fixes, the numbers say we need Medium or bigger (from about $60 a month), where a dedicated
server starts to win on price.

## How far to trust the numbers

- **The test machine was shared and slow.** It had 4 processor cores serving this copy, seven
  other sessions' Supabase stacks, a remote-desktop session and the load generator; the host sat
  near 100% busy. Single queries ran 10–40× slower than the same queries in production when
  healthy. So the milliseconds above are not production's milliseconds.
- **The breaking point still matches production.** The copy stalled between ~200 and ~650
  Supabase requests a minute with the same symptoms production showed on 1 December
  (pg_cron job startup timeouts, PostgREST pool timeouts, everything slowing at once). That is
  why the shopper counts above lean on the 1 December numbers and use this test for _what_
  breaks and _in which order_.
- **Repeats were noisy.** An interleaved repeat (jobs on, off, on, off at 400 a minute) gave
  56%, 46%, 60% and 71% failures, so differences under ~15 points between runs are noise.
- **Not covered:** Realtime (left out of the local stack, as it fails to start under load; it
  was 8% of production statement time), Storage uploads, edge functions, real M-Pesa and email,
  and Vercel's CDN in front of the API. Load came from one address, so the local Auth rate
  limits were raised for the test; production limits them per address.
- **Orders:** 1,023 instead of the planned tens of thousands, because order placement is slow
  (finding 4). Order-heavy screens (finance, console orders) may be slower with more history.

## Reproducing it

The load scripts were kept out of the repository (they hold local-only test tokens). The
recipe: a side Supabase stack on free ports (see the side-stack notes), `supabase start
--ignore-health-check -x studio,imgproxy,vector,logflare,edge-runtime,realtime`, raise
`authenticator`'s statement timeout on that throwaway database so PostgREST can load its schema,
seed with invented `*.load.invalid` merchants, stays and customers, build `@nexg/web`,
`@nexg/admin` and `@nexg/api` against it and run them with `next start`, then drive a
fixed-rate mix (one request every 60/rate seconds, 2 minutes a step) and read
`pg_stat_statements`, `cron.job_run_details`, Kong's and PostgREST's logs after each step.
