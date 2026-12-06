const crypto = require("crypto");

const codeLifeMs = 30000;
const nearMetres = 200;

function reading(lat, lng) {
  if (lat == null || lng == null || lat === "" || lng === "") return null;
  const latitude = Number(lat);
  const longitude = Number(lng);
  if (!Number.isFinite(latitude) || !Number.isFinite(longitude)) return null;
  return { lat: latitude, lng: longitude };
}

function distanceMetres(from, to) {
  const radians = Math.PI / 180;
  const latGap = (to.lat - from.lat) * radians;
  const lngGap = (to.lng - from.lng) * radians;
  const arc = Math.sin(latGap / 2) ** 2
    + Math.cos(from.lat * radians) * Math.cos(to.lat * radians) * Math.sin(lngGap / 2) ** 2;
  return 6371000 * 2 * Math.atan2(Math.sqrt(arc), Math.sqrt(1 - arc));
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
  if (distanceMetres(worker, jobPoint) > nearMetres
    || distanceMetres(entry.user, jobPoint) > nearMetres) {
    return { ok: false, reason: "Both phones need to be at the job" };
  }
  return { ok: true };
}

module.exports = { codeLifeMs, nearMetres, reading, distanceMetres, refreshCode, checkScan };
