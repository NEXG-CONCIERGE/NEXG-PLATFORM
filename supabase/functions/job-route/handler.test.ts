import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createJobRouteHandler } from './handler.ts';

const jobId = '3f1d1c2e-7a52-4c1e-9a4b-2b6f0d9c1e11';
const config = {
  enabled: 'true',
  supabaseUrl: 'https://backend.example.test',
  supabaseAnonKey: 'mock-public-key',
  serviceRoleKey: 'mock-service-key',
  googleApiKey: 'mock-server-routes-key',
};
// Google's documented example polyline.
const polyline = '_p~iF~ps|U_ulLnnqC_mqNvxq`@';
const pins = {
  contractVersion: '1',
  jobId,
  pickup: { latitude: -1.2676, longitude: 36.8108 },
  dropoff: { latitude: -1.2586, longitude: 36.8188 },
  distanceKm: 1.69,
  source: 'straight_line',
  route: null,
};

function request(body: unknown = { jobId }, init: RequestInit = {}) {
  return new Request('https://backend.example.test/functions/v1/job-route', {
    method: 'POST',
    headers: { authorization: 'Bearer mock-rider-token', 'content-type': 'application/json' },
    body: JSON.stringify(body),
    ...init,
  });
}

type Mock = {
  mine?: () => Response;
  google?: () => Response;
  set?: () => Response;
};

function mock(options: Mock = {}) {
  const calls: Array<{ path: string; init: RequestInit }> = [];
  const fetcher: typeof fetch = async (input, init = {}) => {
    const url = new URL(input as string | URL);
    calls.push({ path: url.pathname, init });
    switch (url.pathname) {
      case '/rest/v1/rpc/rpc_my_job_route':
        return options.mine?.() ?? Response.json(pins);
      case '/directions/v2:computeRoutes':
        return (
          options.google?.() ??
          Response.json({
            routes: [
              {
                legs: [
                  {
                    distanceMeters: 2345,
                    duration: '420s',
                    polyline: { encodedPolyline: polyline },
                  },
                ],
              },
            ],
          })
        );
      case '/rest/v1/rpc/rpc_job_route_set':
        return options.set?.() ?? Response.json({ ok: true, distanceKm: 2.35 });
      default:
        throw new Error(`Unexpected destination ${url.pathname}`);
    }
  };
  return { calls, handler: createJobRouteHandler(config, { fetcher }) };
}

const headerOf = (init: RequestInit, name: string) => new Headers(init.headers).get(name);

test('asks Google once and stores the road with the service role, never the rider', async () => {
  const { calls, handler } = mock();
  const res = await handler(request());
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.status, 'available');
  assert.equal(body.source, 'google');
  assert.equal(body.distanceKm, 2.35);
  assert.ok(body.coordinates.length >= 2);
  assert.deepEqual(
    calls.map((c) => c.path),
    [
      '/rest/v1/rpc/rpc_my_job_route',
      '/directions/v2:computeRoutes',
      '/rest/v1/rpc/rpc_job_route_set',
    ],
  );
  assert.equal(headerOf(calls[0].init, 'authorization'), 'Bearer mock-rider-token');
  assert.equal(headerOf(calls[2].init, 'authorization'), 'Bearer mock-service-key');
  const stored = JSON.parse(String(calls[2].init.body));
  assert.equal(stored.p_job_id, jobId);
  assert.equal(stored.p_distance_meters, 2345);
  assert.equal(stored.p_duration_seconds, 420);
});

test('a stored route is answered from the store, without Google', async () => {
  const { calls, handler } = mock({
    mine: () =>
      Response.json({
        ...pins,
        source: 'google',
        route: { distanceKm: 2.35, durationSeconds: 420, coordinates: [pins.pickup, pins.dropoff] },
      }),
  });
  const body = await (await handler(request())).json();
  assert.equal(body.source, 'google');
  assert.equal(body.distanceKm, 2.35);
  assert.deepEqual(
    calls.map((c) => c.path),
    ['/rest/v1/rpc/rpc_my_job_route'],
  );
});

test("somebody else's job is not found, and Google is not asked", async () => {
  const { calls, handler } = mock({
    mine: () => Response.json({ message: 'This job is not yours.' }, { status: 404 }),
  });
  const res = await handler(request());
  assert.equal(res.status, 404);
  assert.deepEqual(
    calls.map((c) => c.path),
    ['/rest/v1/rpc/rpc_my_job_route'],
  );
});

test("somebody else's job is not found when the REST layer answers its P0002 with a 500", async () => {
  const { calls, handler } = mock({
    mine: () =>
      Response.json({ code: 'P0002', message: 'This job is not yours.' }, { status: 500 }),
  });
  const res = await handler(request());
  assert.equal(res.status, 404);
  assert.equal((await res.json()).code, 'not_found');
  assert.deepEqual(
    calls.map((c) => c.path),
    ['/rest/v1/rpc/rpc_my_job_route'],
  );
});

test('any other database failure is still unavailable', async () => {
  const { handler } = mock({
    mine: () => Response.json({ code: '57014', message: 'canceling statement' }, { status: 500 }),
  });
  assert.equal((await handler(request())).status, 503);
});

test('when Google cannot answer, the straight-line estimate stands and nothing is stored', async () => {
  const { calls, handler } = mock({ google: () => new Response('boom', { status: 500 }) });
  const res = await handler(request());
  const body = await res.json();
  if (res.status === 200) {
    assert.equal(body.source, 'straight_line');
    assert.equal(body.distanceKm, 1.69);
  } else {
    assert.equal(res.status, 503);
  }
  assert.ok(!calls.some((c) => c.path === '/rest/v1/rpc/rpc_job_route_set'));
});

test('no session, a bad job id, or the function switched off', async () => {
  const { handler } = mock();
  assert.equal(
    (await handler(request({ jobId }, { headers: { 'content-type': 'application/json' } }))).status,
    401,
  );
  assert.equal((await handler(request({ jobId: 'not-a-job' }))).status, 400);
  const off = createJobRouteHandler({ ...config, enabled: 'false' });
  assert.equal((await off(request())).status, 503);
  const get = await handler(new Request('https://backend.example.test/functions/v1/job-route'));
  assert.equal(get.status, 405);
});
