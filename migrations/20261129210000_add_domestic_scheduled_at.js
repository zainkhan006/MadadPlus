exports.up = async function(knex) {
  await knex.schema.alterTable("domestic_requests", (table) => {
    table.timestamp("scheduled_at", { useTz: true }).nullable();
  });
};

exports.down = async function(knex) {
  await knex.schema.alterTable("domestic_requests", (table) => {
    table.dropColumn("scheduled_at");
  });
};
