const crypto = require("crypto");

const codeLifeMs = 30000;

function reading(lat, lng) {
  if (lat == null || lng == null || lat === "" || lng === "") return null;
  const latitude = Number(lat);
  const longitude = Number(lng);
  if (!Number.isFinite(latitude) || !Number.isFinite(longitude)) return null;
  return { lat: latitude, lng: longitude };
}

function refreshCode(entry, now, userReading, makeCode = () => crypto.randomBytes(16).toString("hex")) {
  if (!entry || now >= entry.expiresAt) {
    return { code: makeCode(), expiresAt: now + codeLifeMs, user: userReading };
  }
  if (userReading) entry.user = userReading;
  return entry;
}

function checkScan(entry, job, body, now) {
  const jobPoint = reading(job?.lat, job?.lng);
  if (!jobPoint) return { ok: false, reason: "This job has no saved location" };
  if (!entry || !body || typeof body.code !== "string") {
    return { ok: false, reason: "No live code for this job" };
  }

  if (body.code !== entry.code || now >= entry.expiresAt) {
    return { ok: false, reason: "That QR code is no longer valid. Ask the customer for a new one." };
  }

  const worker = reading(body.lat, body.lng);
  if (!worker) return { ok: false, reason: "The worker's location is unavailable" };
  if (!entry.user) return { ok: false, reason: "The customer's location is unavailable" };
  return { ok: true };
}

module.exports = { codeLifeMs, reading, refreshCode, checkScan };
