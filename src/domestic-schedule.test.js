const { beforeEach, test } = require("node:test");
const assert = require("node:assert/strict");
const Module = require("node:module");

const routes = new Map();
const bookings = [];
const events = [];

function app() {}
app.use = () => {};
for (const method of ["get", "post", "patch", "put", "delete"]) {
  app[method] = (path, ...handlers) => routes.set(method + " " + path, handlers.at(-1));
}

function db(table) {
  const filters = [];
  let columns = [];
  const rows = () => {
    if (table === "users") return [{ id: "user-1" }];
    if (table === "providers") {
      return [{ id: "provider-1", specialisation_id: "trade-1", status: "ONLINE" }];
    }
    if (table === "receipt_components as component") return [];
    assert.equal(table, "domestic_requests as r");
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
