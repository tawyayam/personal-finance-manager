import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { setTimeout } from "node:timers/promises";

// Run using three PostgreSQL connections to a disposable migrated database.
export async function verifyEntrustedConcurrency(admin, first, second) {
  const user = randomUUID();
  const arrangement = randomUUID();
  const initial = randomUUID();
  const firstReturn = randomUUID();
  const secondReturn = randomUUID();
  const claims = JSON.stringify({
    sub: user, role: "authenticated", is_anonymous: false,
    app_metadata: { provider: "google" }, amr: [{ method: "oauth" }],
  });
  const { rows: [{ date }] } = await admin.query("select (now() at time zone 'Asia/Muscat')::date::text as date");
  const { rows: [{ pid }] } = await second.query("select pg_backend_pid() as pid");
  let competing;

  async function start(client) {
    await client.query("begin");
    await client.query("set local role authenticated");
    await client.query("select set_config('request.jwt.claims', $1, true)", [claims]);
  }

  function create(client, transaction, payload, version) {
    return client.query("select public.save_entrusted_movement('create', $1, $2, $3::jsonb, $4) as arrangement",
      [arrangement, transaction, payload, version]);
  }

  async function race(winner, other, expect) {
    await start(first);
    await start(second);
    await winner();
    competing = other();
    competing.catch(() => {});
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
    assert.equal(waiting, true, "The concurrent call must wait on the workspace lock");
    await first.query("commit");
    await expect(competing);
    await second.query("rollback");
  }

  await admin.query("insert into auth.users (id) values ($1)", [user]);
  try {
    await start(first);
    await first.query("select public.ensure_profile()");
    const { rows: [{ setup }] } = await first.query("select public.finalize_workspace_setup($1::jsonb, '0') as setup", [{
      opening_date: date,
      accounts: [
        { name: "Bank Nizwa", account_type: "bank", amount_baisa: "100000" },
        { name: "Bank Muscat", account_type: "bank", amount_baisa: "0" },
      ],
      obligations: [], savings: [],
    }]);
    const account = setup.accounts.find(({ name }) => name === "Bank Nizwa").id;
    await first.query("commit");

    const receipt = { kind: "entrusted_initial", counterparty: "Fixture", destination_account_id: account,
      amount_baisa: "100000", effective_on: date, description: "Initial receipt" };
    await race(() => create(first, initial, receipt, "1"), () => create(second, initial, receipt, "1"),
      async (result) => assert.equal((await result).rows[0].arrangement, arrangement));

    // Both individual requests fit the liability, and both combined fit the cash.
    const returned = { kind: "entrusted_return", source_account_id: account,
      amount_baisa: "60000", effective_on: date, description: "Concurrent return" };
    await race(() => create(first, firstReturn, returned, "2"), () => create(second, secondReturn, returned, "2"),
      async (result) => assert.rejects(result, { code: "PT409" }));
    await start(second);
    await assert.rejects(create(second, secondReturn, returned, "3"), { code: "P6002" });
    await second.query("rollback");

    await start(first);
    const { rows: [{ data }] } = await first.query("select public.get_entrusted_workspace($1) as data", [arrangement]);
    assert.equal(data.data_version, "3");
    assert.equal(data.cash_baisa, "140000");
    assert.equal(data.entrusted_baisa, "40000");
    assert.deepEqual(data.arrangements.map(({ id }) => id), [arrangement]);
    assert.deepEqual(new Set(data.transactions.map(({ id }) => id)), new Set([initial, firstReturn]));
    await first.query("commit");
  } finally {
    await first.query("rollback");
    if (competing) await competing.catch(() => {});
    await second.query("rollback");
    for (const table of ["financial_transactions", "obligations", "categories", "financial_accounts", "profiles"]) {
      await admin.query("delete from finance_private." + table + " where user_id = $1", [user]);
    }
    await admin.query("delete from auth.users where id = $1", [user]);
  }
}
