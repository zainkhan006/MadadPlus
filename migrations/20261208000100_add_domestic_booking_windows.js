exports.up = async function(knex) {
  await knex.schema.alterTable("domestic_requests", (table) => {
    table.timestamp("window_start_at", { useTz: true });
    table.timestamp("started_at", { useTz: true });
    table.timestamp("finished_at", { useTz: true });
  });

  if (await knex.schema.hasColumn("domestic_requests", "payment_confirmed_at")) {
    await knex("domestic_requests").whereNotNull("payment_confirmed_at")
      .update({ finished_at: knex.ref("payment_confirmed_at") });
  }
  // A receipt proves this job already began under the legacy flow.
  await knex.raw(`
    update domestic_requests as request
    set started_at = receipt.created_at,
        finished_at = coalesce(request.finished_at, receipt.declined_at)
    from (
      select request_id, min(created_at) as created_at,
        max(responded_at) filter (where status = 'DECLINED') as declined_at
      from receipts group by request_id
    ) as receipt
    where request.id = receipt.request_id and request.status = 'ACCEPTED'
  `);
};

exports.down = async function(knex) {
  await knex.schema.alterTable("domestic_requests", (table) => {
    table.dropColumns("window_start_at", "started_at", "finished_at");
  });
};
