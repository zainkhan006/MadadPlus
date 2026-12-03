const bucket = "job-photos";
const validId = (value) => typeof value === "string" && /^[a-f0-9]{32}$/.test(value);
const variants = ["original", "thumbnail"];

function validSelection(submission, photos) {
  return validId(submission) && Array.isArray(photos) &&
    photos.every(validId) && new Set(photos).size === photos.length;
}

function objectName(submission, photo, variant) {
  return `${submission}/${photo}/${variant}`;
}

async function storedNames(db, names) {
  if (!names.length) return new Set();
  const rows = await db("storage.objects").where("bucket_id", bucket)
    .whereIn("name", names).pluck("name");
  return new Set(rows);
}

async function storageCall(path, method, body) {
  const root = process.env.SUPABASE_URL?.replace(/\/$/, "") + "/storage/v1";
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !process.env.SUPABASE_URL) throw new Error("Photo storage is not configured");
  const response = await fetch(`${root}/${path}`, {
    method,
    headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(20000)
  });
  if (!response.ok) throw new Error("Photo storage request failed");
  return { root, response };
}

async function sign(name, upload) {
  const action = upload ? "object/upload/sign" : "object/sign";
  const { root, response } = await storageCall(`${action}/${bucket}/${name}`, "POST", upload ? {} : { expiresIn: 300 });
  const data = await response.json();
  const path = upload ? data.url : data.signedURL;
  if (typeof path !== "string" || !path.startsWith("/object/")) throw new Error("Invalid storage link");
  return root + path;
}

async function clearSkipped(db, submission, kept, remove = names =>
  storageCall(`object/${bucket}`, "DELETE", { prefixes: names })) {
  const stored = await db("storage.objects").where("bucket_id", bucket)
    .whereLike("name", submission + "/%").pluck("name");
  const keep = new Set(kept.flatMap(id => variants.map(v => objectName(submission, id, v))));
  const unused = stored.filter(name => !keep.has(name));
  for (let i = 0; i < unused.length; i += 100) await remove(unused.slice(i, i + 100));
}

function installPhotoRoutes(app, db, signObject = sign) {
  app.post("/api/v1/job-photo-uploads", async (req, res) => {
    const { submission, photo } = req.body;
    if (!validId(submission) || !validId(photo)) return res.status(400).json({ error: "Invalid photo" });
    try {
      const booked = await db("domestic_requests").select("id").where("photo_submission", submission).first();
      if (booked) return res.status(409).json({ error: "Booking already submitted." });
      const names = variants.map((v) => objectName(submission, photo, v));
      const stored = await storedNames(db, names);
      const links = {};
      for (const [i, variant] of variants.entries()) {
        links[variant] = stored.has(names[i]) ? null : await signObject(names[i], true);
      }
      res.json(links);
    } catch {
      res.status(503).json({ error: "Photo upload is unavailable." });
    }
  });

  app.get("/api/v1/domestic-requests/:requestId/photos/:photo/:variant", async (req, res) => {
    const { requestId, photo, variant } = req.params;
    if (!validId(photo) || !variants.includes(variant)) return res.sendStatus(404);
    try {
      const row = await db("domestic_requests").select("photo_submission", "photo_ids")
        .where("id", requestId).first();
      if (!row?.photo_ids?.includes(photo)) return res.sendStatus(404);
      const url = await signObject(objectName(row.photo_submission, photo, variant), false);
      res.set("Cache-Control", "private, no-store").redirect(302, url);
    } catch {
      res.sendStatus(503);
    }
  });
}

async function checkSubmission(trx, submission, photos, userId) {
  // Serialize two attempts after a timeout, including the first insert.
  await trx.raw("SELECT pg_advisory_xact_lock(hashtextextended(?, 0))", [submission]);
  const old = await trx("domestic_requests").select("id", "user_id")
    .where("photo_submission", submission).first();
  if (old) return old.user_id === userId
    ? { statusCode: 200, requestId: old.id }
    : { statusCode: 409, body: { error: "Submission already used" } };
  const names = photos.flatMap(p => variants.map(v => objectName(submission, p, v)));
  const found = await storedNames(trx, names);
  if (found.size !== names.length) return { statusCode: 409, body: { error: "Photo upload is incomplete" } };
  return null;
}

module.exports = { validSelection, installPhotoRoutes, checkSubmission, clearSkipped };

