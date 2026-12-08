const WINDOW_MS = 2 * 60 * 60 * 1000;
const conflictMessage = "This time overlaps another job. Choose a different time or provider.";

function validScheduledAt(value) {
  const isoTimestamp = /^(?!0000)\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-]\d{2}:[0-5]\d)$/;
  if (typeof value !== "string" || !isoTimestamp.test(value) || !Number.isFinite(Date.parse(value))) {
    return false;
  }
  const date = value.slice(0, 10);
  return new Date(date + "T00:00:00Z").toISOString().slice(0, 10) === date;
}

function openBookings(db, providerId) {
  return db("domestic_requests")
    .where({ provider_id: providerId, status: "ACCEPTED" })
    .whereNull("finished_at");
}

async function windowAvailable(db, providerId, start) {
  const earliestConflict = new Date(start.getTime() - WINDOW_MS);
  const end = new Date(start.getTime() + WINDOW_MS);
  return !(await openBookings(db, providerId)
    .whereRaw("coalesce(window_start_at, scheduled_at, updated_at) > ?", [earliestConflict])
    .whereRaw("coalesce(window_start_at, scheduled_at, updated_at) < ?", [end])
    .first("id"));
}

function waitingToStart(booking) {
  return booking.status === "ACCEPTED" && !booking.started_at && !booking.finished_at &&
    Boolean(booking.scheduled_at || booking.window_start_at);
}

function lockProvider(trx, providerId) {
  return trx("providers").where({ id: providerId }).forUpdate().first("id");
}

function activeBooking(trx, providerId) {
  // The old flow did not persist every completion, so only tracked starts can
  // prove that an accepted job is still active.
  return openBookings(trx, providerId).whereNotNull("window_start_at")
    .whereNotNull("started_at").first("id");
}

async function acceptBooking(db, providerId, requestId, clock = () => new Date()) {
  return db.transaction(async (trx) => {
    // Lock the provider, not just the request: two different rows can overlap.
    await lockProvider(trx, providerId);
    const pending = { id: requestId, provider_id: providerId, status: "PENDING" };
    const request = await trx("domestic_requests").where(pending).forUpdate().first();
    if (!request) return "Request is not pending for this provider";
    const now = clock();
    const start = request.scheduled_at ? new Date(request.scheduled_at) : now;
    if (!(await windowAvailable(trx, providerId, start))) return conflictMessage;

    const startNow = !request.scheduled_at && !(await activeBooking(trx, providerId));
    await trx("domestic_requests").where(pending).update({
      status: "ACCEPTED",
      window_start_at: start,
      started_at: startNow ? now : null,
      updated_at: now
    });
    return null;
  });
}

async function startBooking(db, providerId, requestId, clock = () => new Date()) {
  return db.transaction(async (trx) => {
    await lockProvider(trx, providerId);
    const keys = { id: requestId, provider_id: providerId, status: "ACCEPTED" };
    const job = await trx("domestic_requests").where(keys).forUpdate().first();
    if (job?.started_at && !job.finished_at) return null;
    if (!job || !waitingToStart(job)) return "This job is not waiting to start";
    if (await activeBooking(trx, providerId)) return "Finish your current job before starting another";

    const now = clock();
    await trx("domestic_requests").where(keys).update({
      window_start_at: job.window_start_at ?? job.scheduled_at,
      started_at: now,
      updated_at: now
    });
    return null;
  });
}

function finishBooking(db, requestId, providerId) {
  const booking = db("domestic_requests").where({ id: requestId, status: "ACCEPTED" });
  if (providerId) {
    booking.where({ provider_id: providerId }).where(function () {
      // Before this migration, immediate jobs started automatically on acceptance.
      this.whereNotNull("started_at").orWhere(function () {
        this.whereNull("window_start_at").whereNull("scheduled_at");
      });
    });
  }
  return booking.whereNull("finished_at").update({ finished_at: db.fn.now(), updated_at: db.fn.now() });
}

module.exports = { acceptBooking, conflictMessage, finishBooking, startBooking, validScheduledAt, waitingToStart, windowAvailable };
