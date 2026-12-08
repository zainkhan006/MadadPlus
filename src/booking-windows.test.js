const assert = require("node:assert/strict");
const test = require("node:test");
const { acceptBooking, conflictMessage, finishBooking, startBooking, waitingToStart, windowAvailable } = require("./booking-windows");

function time(hm) {
  return new Date(`2027-01-08T${hm}:00Z`);
}

function fixture(rows, now = time("10:00")) {
  const providerLocks = new Map();
  function queries(inTransaction = null) {
    const query = (table) => {
      const source = table === "providers" ? [{ id: "qasim" }, { id: "other" }] : rows;
      const filters = [];
      let locked = false;
      let providerId;
      const select = () => source.filter((row) => filters.every((matches) => matches(row)));
      return {
        where(keys) {
          if (typeof keys === "function") {
            assert.equal(table, "domestic_requests");
            filters.push((row) => row.started_at != null ||
              (row.window_start_at == null && row.scheduled_at == null));
          } else {
            providerId = keys.id;
            filters.push((row) => Object.entries(keys).every(([key, value]) => row[key] === value));
          }
          return this;
        },
        whereNull(column) {
          filters.push((row) => row[column] == null);
          return this;
        },
        whereNotNull(column) {
          filters.push((row) => row[column] != null);
          return this;
        },
        whereRaw(sql, [value]) {
          const start = (row) => row.window_start_at ?? row.scheduled_at ?? row.updated_at;
          if (sql === "coalesce(window_start_at, scheduled_at, updated_at) > ?") {
            filters.push((row) => start(row) > value);
          } else {
            assert.equal(sql, "coalesce(window_start_at, scheduled_at, updated_at) < ?");
            filters.push((row) => start(row) < value);
          }
          return this;
        },
        forUpdate() {
          locked = true;
          return this;
        },
        async first() {
          if (table === "providers" && locked) {
            const predecessor = providerLocks.get(providerId);
            let release;
            providerLocks.set(providerId, new Promise((resolve) => { release = resolve; }));
            inTransaction.push(release);
            await predecessor;
          }
          return select()[0];
        },
        async update(values) {
          const matched = select();
          matched.forEach((row) => Object.assign(row, values));
          return matched.length;
        }
      };
    };
    query.fn = { now: () => now };
    return query;
  }
  const db = queries();
  db.transaction = async (work) => {
    const unlock = [];
    try { return await work(queries(unlock)); }
    finally { unlock.forEach((release) => release()); }
  };
  return db;
}

function request(id, scheduledAt, providerId = "qasim") {
  return { id, provider_id: providerId, status: "PENDING", scheduled_at: scheduledAt };
}

test("pending requests do not hold time; accepted windows overlap only for the same provider", async () => {
  const first = request("first", time("10:00"));
  const db = fixture([first]);
  assert.equal(await windowAvailable(db, "qasim", time("10:30")), true);
  assert.equal(await acceptBooking(db, "qasim", first.id, () => time("09:00")), null);
  assert.equal(waitingToStart(first), true);
  assert.equal(await windowAvailable(db, "qasim", time("10:30")), false);
  assert.equal(await windowAvailable(db, "qasim", time("09:30")), false);
  assert.equal(await windowAvailable(db, "qasim", time("08:00")), true);
  assert.equal(await windowAvailable(db, "qasim", time("12:00")), true);
  assert.equal(await windowAvailable(db, "other", time("10:30")), true);
});

test("concurrent accepts for overlapping requests reserve only one window", async () => {
  const rows = [request("a", time("10:00")), request("b", time("10:30"))];
  const db = fixture(rows);
  const results = await Promise.all(rows.map((row) => acceptBooking(db, "qasim", row.id)));
  assert.deepEqual(results, [null, conflictMessage]);
  assert.deepEqual(rows.map((row) => row.status), ["ACCEPTED", "PENDING"]);
});

test("an immediate request cannot be accepted when its window hits a future booking", async () => {
  const db = fixture([request("now", null), request("later", time("16:00"))]);
  await acceptBooking(db, "qasim", "later", () => time("12:00"));
  assert.equal(await windowAvailable(db, "qasim", time("15:00")), false);
  assert.equal(await acceptBooking(db, "qasim", "now", () => time("15:00")), conflictMessage);
});

test("an overrunning job permits acceptance after its window, with the next start waiting", async () => {
  const current = request("active", null);
  const next = request("next", null);
  const db = fixture([current, next], time("17:30"));
  await acceptBooking(db, "qasim", "active", () => time("15:00"));
  assert.equal(await acceptBooking(db, "qasim", "next", () => time("17:00")), null);
  assert.equal(waitingToStart(next), true);
  assert.match(await startBooking(db, "qasim", "next"), /Finish your current job/);
  assert.equal(await finishBooking(db, "active", "qasim"), 1);
  assert.equal(await startBooking(db, "qasim", "next", () => time("17:30")), null);
  assert.equal(waitingToStart(next), false);
  assert.deepEqual(next.window_start_at, time("17:00"));
  assert.deepEqual(next.started_at, time("17:30"));
});

test("finishing early releases only the active job and keeps future reservations", async () => {
  const futureDay = new Date("2027-01-10T16:00:00Z");
  const db = fixture([request("current", time("14:00")), request("later", futureDay)], time("15:30"));
  await acceptBooking(db, "qasim", "current");
  await acceptBooking(db, "qasim", "later");
  assert.equal(await startBooking(db, "qasim", "current", () => time("14:00")), null);
  assert.equal(await finishBooking(db, "later", "qasim"), 0);
  assert.equal(await finishBooking(db, "current", "other"), 0);
  assert.equal(await windowAvailable(db, "qasim", time("15:30")), false);
  assert.equal(await finishBooking(db, "current", "qasim"), 1);
  assert.equal(await windowAvailable(db, "qasim", time("15:30")), true);
  assert.equal(await windowAvailable(db, "qasim", futureDay), false);
});
