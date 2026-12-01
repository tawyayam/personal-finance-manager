import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { setTimeout } from "node:timers/promises";

// Run using three PostgreSQL connections to a disposable migrated database.
export async function verifyPrincipalConcurrency(admin, first, second) {
  const user = randomUUID();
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

  async function race(createFirst, createOther, expectOther) {
    await start(first);
    await start(second);
    await createFirst();
    competing = createOther();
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
    assert.equal(waiting, true, "The competing call must wait on the workspace lock");
    await first.query("commit");
    await expectOther(competing);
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

    for (const [direction, originationKind, repaymentKind, initialVersion, expectedCash] of [
      ["payable", "principal_borrowed", "principal_repaid", 1, "130000"],
      ["receivable", "principal_lent", "principal_collected", 3, "100000"],
    ]) {
      const arrangement = randomUUID();
      const origination = randomUUID();
      const firstPayment = randomUUID();
      const secondPayment = randomUUID();
      const create = (client, transaction, payload, version) => client.query(
        "select public.save_principal_movement('create', $1, $2, $3, $4::jsonb, $5) as arrangement",
        [direction, arrangement, transaction, payload, String(version)],
      );
      const original = { kind: originationKind, counterparty: "Fixture", account_id: account,
        amount_baisa: "80000", effective_on: date, description: "Initial principal" };
      await race(
        () => create(first, origination, original, initialVersion),
        () => create(second, origination, original, initialVersion),
        async (result) => assert.equal((await result).rows[0].arrangement, arrangement),
      );

      // Each payment fits by itself. Combined, they exceed principal while cash can cover both.
      const repayment = { kind: repaymentKind, account_id: account,
        amount_baisa: "50000", effective_on: date, description: "Concurrent payment" };
      await race(
        () => create(first, firstPayment, repayment, initialVersion + 1),
        () => create(second, secondPayment, repayment, initialVersion + 1),
        async (result) => assert.rejects(result, { code: "PT409" }),
      );
      await start(second);
      await assert.rejects(create(second, secondPayment, repayment, initialVersion + 2), { code: "P7002" });
      await second.query("rollback");

      await start(first);
      const { rows: [{ data }] } = await first.query(
        "select public.get_principal_workspace($1, $2) as data", [direction, arrangement],
      );
      assert.equal(data.data_version, String(initialVersion + 2));
      assert.equal(data.cash_baisa, expectedCash);
      assert.deepEqual(data.arrangements.map(({ id, outstanding_baisa }) => [id, outstanding_baisa]), [[arrangement, "30000"]]);
      assert.deepEqual(new Set(data.transactions.map(({ id }) => id)), new Set([origination, firstPayment]));
      await first.query("commit");
    }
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
