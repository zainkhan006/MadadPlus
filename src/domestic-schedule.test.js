const { beforeEach, test } = require("node:test");
const assert = require("node:assert/strict");
const Module = require("node:module");

const routes = new Map();
const bookings = [];
const events = [];
const objects = new Set();

function app() {}
app.use = () => {};
for (const method of ["get", "post", "patch", "put", "delete"]) {
  app[method] = (path, ...handlers) => routes.set(method + " " + path, handlers.at(-1));
}

function db(table) {
  if (table === "storage.objects") {
    let names;
    return {
      where(key, value) { assert.equal(key, "bucket_id"); assert.equal(value, "job-photos"); return this; },
      whereIn(key, values) { assert.equal(key, "name"); names = values; return this; },
      whereLike(key, pattern) {
        assert.equal(key, "name");
        names = [...objects].filter(n => n.startsWith(pattern.slice(0, -1)));
        return this;
      },
      pluck: async () => names.filter(n => objects.has(n))
    };
  }
  const filters = [];
  let columns = [];
  const rows = () => {
    if (table === "users") return [{ id: "user-1" }];
    if (table === "providers") {
      return [{ id: "provider-1", specialisation_id: "trade-1", status: "ONLINE" }];
    }
    if (table === "receipt_components as component") return [];
    assert.ok(["domestic_requests", "domestic_requests as r"].includes(table));
    return bookings
      .filter((row) => filters.every(([column, value]) => row[column] === value))
      .map((row) => {
        const result = { ...row };
        if (!columns.includes("r.scheduled_at")) delete result.scheduled_at;
        return result;
      });
  };
  return {
    join() { return this; },
    leftJoin() { return this; },
    whereIn() { return this; },
    select(...fields) { columns = fields; return this; },
    where(column, value) { filters.push([column.replace(/^r\./, ""), value]); return this; },
    first() { return Promise.resolve(rows()[0]); },
    orderBy() { return Promise.resolve(rows()); },
    insert(row) {
      assert.equal(table, "domestic_requests");
      const created = { ...row, id: "request-" + (bookings.length + 1) };
      if (created.photo_ids) created.photo_ids = JSON.parse(created.photo_ids);
      bookings.push(created);
      return { returning: async () => [{ id: created.id }] };
    }
  };
}
db.raw = (sql) => sql;
db.transaction = (handler) => handler(db);

const stubs = {
  dotenv: { config() {} },
  express: Object.assign(() => app, { json: () => () => {} }),
  cors: () => () => {},
  "socket.io": {
    Server: class {
      on() {}
      to(room) {
        return { emit: (event, payload) => events.push({ room, event, payload }) };
      }
    }
  },
  "./db": db,
  "./dispatch": {}
};
const load = Module._load;
try {
  Module._load = function (request, ...args) {
    return Object.hasOwn(stubs, request) ? stubs[request] : load.call(this, request, ...args);
  };
  require("./server");
} finally {
  Module._load = load;
}

async function request(route, req) {
  const result = { status: 200 };
  await routes.get(route)(req, {
    status(code) { result.status = code; return this; },
    json(payload) { result.body = JSON.parse(JSON.stringify(payload)); }
  });
  return result;
}

const booking = {
  userId: "user-1",
  providerId: "provider-1",
  specialisationId: "trade-1",
  description: "Other",
  address: "Clifton Block 5",
  lat: 24.8138,
  lng: 67.03
};
const create = (body) => request("post /api/v1/domestic-requests", { body });
const list = () => request("get /api/v1/providers/:providerId/requests", {
  params: { providerId: booking.providerId }
});

beforeEach(() => {
  bookings.length = 0;
  events.length = 0;
  objects.clear();
});

test("the scheduled instant persists through creation, live delivery, and both reads", async () => {
  const expected = "2026-11-30T00:30:00.000Z";
  const created = await create({ ...booking, scheduledAt: "2026-11-29T19:30:00-05:00" });
  assert.equal(created.status, 201);
  assert.equal(created.body.scheduledAt, expected);
  assert.equal(bookings[0].scheduled_at.toISOString(), expected);
  const providerEvent = events.find(({ room }) => room === "provider:provider-1");
  assert.equal(providerEvent.event, "domestic.requested");
  assert.equal(providerEvent.payload.scheduledAt.toISOString(), expected);

  const detail = await request("get /api/v1/domestic-requests/:requestId", {
    params: { requestId: created.body.requestId }
  });
  assert.equal(detail.body.scheduledAt, expected);
  assert.equal((await list()).body[0].scheduledAt, expected);
});

test("immediate and older requests have no scheduled instant", async () => {
  const created = await create(booking);
  assert.equal(created.status, 201);
  assert.equal(created.body.scheduledAt, null);
  bookings.push({ ...bookings[0], id: "legacy", scheduled_at: undefined });
  assert.deepEqual((await list()).body.map((row) => row.scheduledAt), [null, null]);
});

test("invalid or ambiguous timestamps are rejected before insertion", async () => {
  for (const scheduledAt of ["", "2026-11-30T15:30:00", "2026-02-30T15:30:00Z", 1796052600]) {
    assert.equal((await create({ ...booking, scheduledAt })).status, 400);
  }
  assert.equal(bookings.length, 0);
  assert.equal(events.length, 0);
});

const submission = "ab".repeat(16);
const photos = ["cd".repeat(16), "ef".repeat(16)];

test("both images must exist before notifying a worker; replay returns the same booking", async () => {
  for (const photo of photos) objects.add(`${submission}/${photo}/original`);
  const body = { ...booking, photoSubmission: submission, photoIds: photos };
  assert.equal((await create(body)).status, 409);
  assert.equal(bookings.length, 0);
  assert.equal(events.length, 0);
  for (const photo of photos) objects.add(`${submission}/${photo}/thumbnail`);
  const first = await create(body);
  assert.equal(first.status, 201);
  assert.deepEqual(first.body.photoIds, photos);
  assert.deepEqual(events.find(e => e.room.startsWith("provider:")).payload.photoIds, photos);
  const replay = await create(body);
  assert.equal(replay.status, 200);
  assert.equal(replay.body.requestId, first.body.requestId);
  assert.equal(events.filter(e => e.room.startsWith("provider:")).length, 1);
  assert.deepEqual((await list()).body[0].photoIds, photos);
  assert.deepEqual((await request("get /api/v1/domestic-requests/:requestId", {
    params: { requestId: first.body.requestId }
  })).body.photoIds, photos);
});

test("a skipped photo stays off the booking and malformed references cannot be submitted", async () => {
  assert.equal((await create({ ...booking, photoSubmission: submission, photoIds: [] })).status, 201);
  assert.deepEqual(bookings[0].photo_ids, []);
  for (const ids of [["../../secret"], [photos[0], photos[0]], null]) {
    assert.equal((await create({ ...booking, photoSubmission: submission, photoIds: ids })).status, 400);
  }
});

test("a partial retry signs only the missing variant and reading checks booking membership", async () => {
  const handlers = {};
  const urls = [];
  require("./job-photos").installPhotoRoutes({
    post: (_, fn) => { handlers.upload = fn; }, get: (_, fn) => { handlers.read = fn; }
  }, db, async (key, upload) => {
    urls.push({key,upload});
    return "https://storage.example/" + key;
  });
  const res = {
    json(value) { this.value = value; }, set() { return this; },
    redirect(code, url) { this.code = code; this.url = url; },
    sendStatus(code) { this.code = code; }
  };
  const photo = photos[0];
  objects.add(`${submission}/${photo}/original`);
  await handlers.upload({body:{submission, photo}}, res);
  assert.equal(res.value.original, null);
  assert.match(res.value.thumbnail, /thumbnail$/);
  bookings.push({id:"booking", photo_submission:submission, photo_ids:[photo]});
  await handlers.read({params:{requestId:"booking", photo:photos[1], variant:"original"}}, res);
  assert.equal(res.code, 404);
  await handlers.read({params:{requestId:"booking", photo, variant:"original"}}, res);
  assert.equal(res.code, 302);
  assert.equal(urls.at(-1).upload, false);
  const dropped = `${submission}/${photos[1]}/original`;
  objects.add(dropped);
  const removed = [];
  await require("./job-photos").clearSkipped(db, submission, [photo], async keys => removed.push(...keys));
  assert.deepEqual(removed, [dropped]);
});
