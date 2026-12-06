const test = require("node:test");
const assert = require("node:assert/strict");
const { refreshCode, checkScan } = require("./presence");

const job = { lat: 24.8138, lng: 67.03 };
const atJob = { lat: 24.8139, lng: 67.0301 };
const farAway = { lat: 24.8238, lng: 67.03 };

function codes() {
  let count = 0;
  return () => `code-${++count}`;
}

test("the current code is accepted when both phones are inside 200 metres", () => {
  const entry = refreshCode(null, 0, atJob, codes());
  const result = checkScan(entry, job, { code: "code-1", ...atJob }, 1000);
  assert.equal(result.ok, true);
});

test("the same code remains valid until exactly 30 seconds after issuance", () => {
  const make = codes();
  const entry = refreshCode(null, 1000, atJob, make);
  const scan = { code: "code-1", ...atJob };
  assert.equal(refreshCode(entry, 30000, atJob, make), entry);
  assert.equal(entry.expiresAt, 31000);
  assert.equal(checkScan(entry, job, scan, 30999).ok, true);
  assert.equal(checkScan(entry, job, scan, 31000).ok, false);
});

test("regeneration gives a fresh 30-second window and rejects the old code", () => {
  const make = codes();
  const original = refreshCode(null, 0, atJob, make);
  const replacement = refreshCode(original, 45000, atJob, make);
  assert.equal(replacement.code, "code-2");
  assert.equal(replacement.expiresAt, 75000);
  assert.equal(checkScan(replacement, job, { code: original.code, ...atJob }, 45000).ok, false);
  assert.equal(checkScan(replacement, job, { code: replacement.code, ...atJob }, 74999).ok, true);
  assert.equal(checkScan(replacement, job, { code: replacement.code, ...atJob }, 75000).ok, false);
});

test("a worker reading beyond 200 metres is rejected", () => {
  const entry = refreshCode(null, 0, atJob, codes());
  const result = checkScan(entry, job, { code: "code-1", ...farAway }, 1000);
  assert.equal(result.ok, false);
});

test("a user reading beyond 200 metres is rejected", () => {
  const entry = refreshCode(null, 0, farAway, codes());
  const result = checkScan(entry, job, { code: "code-1", ...atJob }, 1000);
  assert.equal(result.ok, false);
});

test("a job with no saved location is rejected", () => {
  const entry = refreshCode(null, 0, atJob, codes());
  const result = checkScan(entry, { lat: null, lng: null }, { code: "code-1", ...atJob }, 1000);
  assert.equal(result.ok, false);
});

test("a missing location is rejected and a valid retry can still count", () => {
  const entry = refreshCode(null, 0, atJob, codes());
  assert.equal(checkScan(entry, job, { code: entry.code }, 1000).ok, false);
  assert.equal(checkScan(entry, job, { code: entry.code, ...atJob }, 2000).ok, true);
  const noCustomer = refreshCode(null, 0, null, codes());
  assert.equal(checkScan(noCustomer, job, { code: noCustomer.code, ...atJob }, 1000).ok, false);
});

test("a user location sent with the scan is ignored", () => {
  const entry = refreshCode(null, 0, farAway, codes());
  const result = checkScan(entry, job, {
    code: "code-1",
    ...atJob,
    userLat: atJob.lat,
    userLng: atJob.lng,
    user: atJob
  }, 1000);
  assert.equal(result.ok, false);
});
