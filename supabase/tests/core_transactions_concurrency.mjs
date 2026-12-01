import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { setTimeout } from "node:timers/promises";

// Use three PostgreSQL connections to a disposable database with the migrations applied.
export async function verifyCoreTransactionConcurrency(admin, first, second) {
  const { rows: [{ id }] } = await admin.query("insert into auth.users (id) values (gen_random_uuid()) returning id");
  const claims = JSON.stringify({
    sub: id, role: "authenticated", is_anonymous: false,
    app_metadata: { provider: "google" }, amr: [{ method: "oauth" }],
  });
  const { rows: [{ date }] } = await admin.query("select ((now() at time zone 'Asia/Muscat')::date - 1)::text as date");
  const expenseId = randomUUID();
  const secondExpenseId = randomUUID();
  let competing;
  try {
    await admin.query("insert into finance_private.profiles (user_id) values ($1)", [id]);
    async function start(client) {
      await client.query("begin");
      await client.query("set local role authenticated");
      await client.query("select set_config('request.jwt.claims', $1, true)", [claims]);
    }

    await start(first);
    const { rows: [{ setup }] } = await first.query("select public.finalize_workspace_setup($1::jsonb, '0') as setup", [{
      opening_date: date,
      accounts: [
        { name: "Bank Nizwa", account_type: "bank", amount_baisa: "100000" },
        { name: "Bank Muscat", account_type: "bank", amount_baisa: "0" },
      ],
      obligations: [], savings: [],
    }]);
    const account = setup.accounts.find(({ name }) => name === "Bank Nizwa").id;
    const { rows: [{ workspace }] } = await first.query("select public.get_core_workspace('categories') as workspace");
    const category = workspace.categories.find(({ kind }) => kind === "expense").id;
    await first.query("commit");

    const payload = {
      kind: "expense", source_account_id: account, category_id: category,
      amount_baisa: "80000", effective_on: date, description: "Concurrent debit",
    };
    const debit = (client, key, version) => client.query(
      "select public.save_core_transaction('create', $1, $2::jsonb, $3)", [key, payload, version],
    );
    const { rows: [{ pid }] } = await second.query("select pg_backend_pid() as pid");
    await start(first);
    await start(second);
    await debit(first, expenseId, "1");
    competing = debit(second, secondExpenseId, "1");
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
    assert.equal(waiting, true, "The second debit must wait on the workspace lock");
    await first.query("commit");
    await assert.rejects(competing, { code: "PT409" });
    await second.query("rollback");

    await start(second);
    await assert.rejects(debit(second, secondExpenseId, "2"), { code: "PT422" });
    await second.query("rollback");

    await start(first);
    const { rows: [{ ledger }] } = await first.query("select public.get_core_workspace('account', $1) as ledger", [account]);
    assert.equal(ledger.accounts[0].current_baisa, "20000");
    assert.equal(ledger.data_version, "2");
    assert.deepEqual(ledger.transactions.map(({ id: transactionId }) => transactionId), [expenseId]);
    await first.query("commit");
  } finally {
    await first.query("rollback");
    if (competing) await competing.catch(() => {});
    await second.query("rollback");
    for (const table of ["financial_transactions", "categories", "financial_accounts", "profiles"]) {
      await admin.query("delete from finance_private." + table + " where user_id = $1", [id]);
    }
    await admin.query("delete from auth.users where id = $1", [id]);
  }
}
