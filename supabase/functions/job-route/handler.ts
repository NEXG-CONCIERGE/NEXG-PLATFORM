// The road from the shop to the customer for a rider's job, from Google
// Routes, stored once on the job (20270365000100). Riders are paid on it.
//
// POST { jobId } with the rider's session.
//   1. rpc_my_job_route (the rider's session): the job must be theirs and open.
//      A route already stored is answered from the store.
//   2. Google Routes, driving, shop to customer.
//   3. rpc_job_route_set (service role): stores it. A rider can ask for the
//      route but never set it.
// When Google cannot answer, the job keeps its straight-line estimate and the
// answer says so; nothing waits on a route.

import {
  isCoordinate,
  isObject,
  readBoundedJson,
  type Coordinate,
} from '../maps-routes/contract.ts';
import { computeGoogleRoute } from '../maps-routes/google.ts';

const REQUEST_TIMEOUT_MS = 12_000;
const MAX_REQUEST_BYTES = 1_024;
const MAX_RPC_RESPONSE_BYTES = 262_144;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Config = {
  enabled?: string;
  googleApiKey?: string;
  supabaseUrl?: string;
  supabaseAnonKey?: string;
  serviceRoleKey?: string;
};

type Options = { fetcher?: typeof fetch; timeoutMs?: number };

const statuses = {
  invalid_request: 400,
  unauthenticated: 401,
  not_found: 404,
  method_not_allowed: 405,
  unavailable: 503,
} as const;
type ErrorCode = keyof typeof statuses;

function json(body: Record<string, unknown>, status = 200) {
  return Response.json(
    { contractVersion: '1', ...body },
    { status, headers: { 'cache-control': 'no-store' } },
  );
}

function failure(code: ErrorCode) {
  return json({ code }, statuses[code]);
}

type Stored = { distanceKm: number; durationSeconds: number; coordinates: Coordinate[] };

function stored(value: unknown): Stored | null {
  if (!isObject(value)) return null;
  const { distanceKm, durationSeconds, coordinates } = value;
  if (typeof distanceKm !== 'number' || !Number.isFinite(distanceKm)) return null;
  if (!Array.isArray(coordinates) || !coordinates.every(isCoordinate)) return null;
  return {
    distanceKm,
    durationSeconds: typeof durationSeconds === 'number' ? durationSeconds : 0,
    coordinates,
  };
}

export function createJobRouteHandler(config: Config, options: Options = {}) {
  const fetcher = options.fetcher ?? fetch;
  const timeoutMs = options.timeoutMs ?? REQUEST_TIMEOUT_MS;
  const googleApiKey = config.googleApiKey?.trim();
  const anonKey = config.supabaseAnonKey?.trim();
  const serviceKey = config.serviceRoleKey?.trim();
  let base: URL | undefined;
  try {
    const url = new URL(config.supabaseUrl ?? '');
    if (url.protocol === 'https:' || url.protocol === 'http:') base = url;
  } catch {
    // An invalid deployment URL leaves the function unavailable.
  }

  return async function jobRoute(request: Request): Promise<Response> {
    if (request.method !== 'POST') return failure('method_not_allowed');
    if (config.enabled !== 'true' || !googleApiKey || !anonKey || !serviceKey || !base) {
      return failure('unavailable');
    }
    const authorization = request.headers.get('authorization');
    if (
      !authorization ||
      authorization.length > 8_192 ||
      !/^Bearer [\w.-]+$/i.test(authorization)
    ) {
      return failure('unauthenticated');
    }

    const signal = AbortSignal.any([request.signal, AbortSignal.timeout(timeoutMs)]);
    let jobId: unknown;
    try {
      const body = await readBoundedJson(request, MAX_REQUEST_BYTES, signal);
      jobId = isObject(body) ? body.jobId : undefined;
    } catch {
      return failure(signal.aborted ? 'unavailable' : 'invalid_request');
    }
    if (typeof jobId !== 'string' || !UUID.test(jobId)) return failure('invalid_request');

    const rpc = (name: string, body: Record<string, unknown>, asService: boolean) =>
      fetcher(new URL(`/rest/v1/rpc/${name}`, base), {
        method: 'POST',
        headers: {
          apikey: asService ? serviceKey : anonKey,
          authorization: asService ? `Bearer ${serviceKey}` : authorization,
          'content-type': 'application/json',
        },
        body: JSON.stringify(body),
        redirect: 'error',
        signal,
      });

    try {
      /* 1. The rider's own open job. */
      const mine = await rpc('rpc_my_job_route', { p_job_id: jobId }, false);
      if (!mine.ok) {
        if (
          mine.status === 401 ||
          mine.status === 400 ||
          mine.status === 404 ||
          mine.status === 403
        ) {
          void mine.body?.cancel().catch(() => {});
          return failure(mine.status === 401 ? 'unauthenticated' : 'not_found');
        }
        /* rpc_my_job_route raises P0002 for a job that is not the caller's, and the live REST
           layer answers that with a 500, so read the error's code before calling it unavailable. */
        const error = await readBoundedJson(mine, MAX_RPC_RESPONSE_BYTES, signal).catch(() => null);
        return failure(isObject(error) && error.code === 'P0002' ? 'not_found' : 'unavailable');
      }
      const job = await readBoundedJson(mine, MAX_RPC_RESPONSE_BYTES, signal);
      if (!isObject(job) || job.jobId !== jobId) return failure('unavailable');

      const known = stored(job.route);
      if (known) return json({ jobId, status: 'available', source: 'google', ...known });

      const pickup = job.pickup;
      const dropoff = job.dropoff;
      const estimate = typeof job.distanceKm === 'number' ? job.distanceKm : null;
      if (!isCoordinate(pickup) || !isCoordinate(dropoff)) {
        return json({
          jobId,
          status: 'unavailable',
          source: 'straight_line',
          distanceKm: estimate,
        });
      }

      /* 2. Google, driving, shop to customer. */
      const route = await computeGoogleRoute(
        fetcher,
        googleApiKey,
        {
          contractVersion: '1',
          requestId: `job-${jobId}`,
          contextId: jobId,
          travelMode: 'DRIVE',
          stops: [
            { id: 'pickup', latitude: pickup.latitude, longitude: pickup.longitude },
            { id: 'dropoff', latitude: dropoff.latitude, longitude: dropoff.longitude },
          ],
        },
        signal,
      );
      const leg = route.status === 'available' ? route.legs[0] : undefined;
      if (!leg) {
        return json({
          jobId,
          status: 'unavailable',
          source: 'straight_line',
          distanceKm: estimate,
        });
      }

      /* 3. Stored with the service role; the first route stored stays. */
      const set = await rpc(
        'rpc_job_route_set',
        {
          p_job_id: jobId,
          p_distance_meters: Math.max(1, Math.round(leg.distanceMeters)),
          p_duration_seconds: Math.round(leg.durationSeconds),
          p_coordinates: leg.coordinates,
        },
        true,
      );
      if (!set.ok) {
        void set.body?.cancel().catch(() => {});
        return json({
          jobId,
          status: 'unavailable',
          source: 'straight_line',
          distanceKm: estimate,
        });
      }
      void set.body?.cancel().catch(() => {});
      return json({
        jobId,
        status: 'available',
        source: 'google',
        distanceKm: Math.round(leg.distanceMeters / 10) / 100,
        durationSeconds: Math.round(leg.durationSeconds),
        coordinates: leg.coordinates,
      });
    } catch {
      return failure('unavailable');
    }
  };
}
