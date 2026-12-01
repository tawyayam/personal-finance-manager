import assert from "node:assert/strict";
import { setTimeout } from "node:timers/promises";

// Pass three independent PostgreSQL clients on a disposable database with migrations applied.
// The admin can provision fixtures and inspect pg_stat_activity. The writers assume authenticated.
export async function verifyOpeningSetupConcurrency(admin, first, second) {
  const { rows: [{ id }] } = await admin.query("insert into auth.users (id) values (gen_random_uuid()) returning id");
  const claims = JSON.stringify({
    sub: id, role: "authenticated", is_anonymous: false,
    app_metadata: { provider: "google" }, amr: [{ method: "oauth" }],
  });
  const payload = (date, amount) => JSON.stringify({
    opening_date: date,
    accounts: [
      { name: "Bank Nizwa", account_type: "bank", amount_baisa: amount },
      { name: "Bank Muscat", account_type: "bank", amount_baisa: "0" },
    ],
    obligations: [],
    savings: [],
  });
  const finalize = (client, date, amount) =>
    client.query("select public.finalize_workspace_setup($1::jsonb, '0') as saved", [payload(date, amount)]);
  let retry;

  try {
    await admin.query("insert into finance_private.profiles (user_id) values ($1)", [id]);
    const { rows: [{ pid }] } = await second.query("select pg_backend_pid() as pid");
    for (const client of [first, second]) {
      await client.query("begin");
      await client.query("set local role authenticated");
      await client.query("select set_config('request.jwt.claims', $1, true)", [claims]);
    }

    const { rows: [{ saved }] } = await finalize(first, "2026-12-01", "1000");
    assert.equal(saved.already_finalized, false);
    retry = finalize(second, "2026-12-02", "9000");
    retry.catch(() => {});

    const deadline = Date.now() + 5000;
    let waiting = false;
    while (Date.now() < deadline) {
      const { rows: [activity] } = await admin.query("select wait_event_type from pg_stat_activity where pid = $1", [pid]);
      if (activity?.wait_event_type === "Lock") {
        waiting = true;
        break;
      }
      await setTimeout(40);
    }
    assert.equal(waiting, true, "The second connection must wait on the workspace lock");
    await first.query("commit");
    const { rows: [{ saved: retried }] } = await retry;
    assert.deepEqual(retried, { ...saved, already_finalized: true });
    assert.equal(retried.data_version, "1");
    assert.equal(retried.accounts.length, 2);
    assert.equal(retried.categories.length, 9);
    assert.equal(retried.totals.cash, "1000");
    await second.query("commit");
  } finally {
    await first.query("rollback");
    if (retry) await retry.catch(() => {});
    await second.query("rollback");
    await admin.query("delete from finance_private.categories where user_id = $1", [id]);
    await admin.query("delete from finance_private.financial_accounts where user_id = $1", [id]);
    await admin.query("delete from finance_private.profiles where user_id = $1", [id]);
    await admin.query("delete from auth.users where id = $1", [id]);
  }
}
