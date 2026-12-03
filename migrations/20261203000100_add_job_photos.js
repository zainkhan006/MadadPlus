exports.up = (knex) => knex.schema.alterTable("domestic_requests", (table) => {
  table.string("photo_submission", 32).unique();
  table.jsonb("photo_ids").notNullable().defaultTo("[]");
});

exports.down = (knex) => knex.schema.alterTable("domestic_requests", (table) => {
  table.dropColumn("photo_submission");
  table.dropColumn("photo_ids");
});

