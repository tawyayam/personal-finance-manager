import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { setTimeout } from "node:timers/promises";

// Run with three independent connections to a disposable migrated PostgreSQL database.
export async function verifyBudgetSavingsConcurrency(admin, first, second) {
  const user = randomUUID();
  const firstGoal = randomUUID();
  const secondGoal = randomUUID();
  const initial = randomUUID();
  const claims = JSON.stringify({
    sub: user, role: "authenticated", is_anonymous: false,
    app_metadata: { provider: "google" }, amr: [{ method: "oauth" }],
  });
  const { rows: [{ date, month }] } = await admin.query(`
    select today::text as date, date_trunc('month', today::timestamp)::date::text as month
    from (select (now() at time zone 'Asia/Muscat')::date as today) clock
  `);
  const { rows: [{ pid }] } = await second.query("select pg_backend_pid() as pid");
  let competing;

  async function start(client) {
    await client.query("begin");
    await client.query("set local role authenticated");
    await client.query("select set_config('request.jwt.claims', $1, true)", [claims]);
  }

  async function race(writeFirst, writeSecond, verifySecond) {
    await start(first);
    await start(second);
    await writeFirst();
    competing = writeSecond();
    competing.catch(() => {});
    const deadline = Date.now() + 5000;
    let locked = false;
    while (Date.now() < deadline) {
      const { rows: [activity] } = await admin.query("select wait_event_type from pg_stat_activity where pid = $1", [pid]);
      if (activity?.wait_event_type === "Lock") {
        locked = true;
        break;
      }
      await setTimeout(40);
    }
    assert.equal(locked, true, "The competing operation must wait for the workspace lock");
    await first.query("commit");
    await verifySecond(competing);
    await second.query("rollback");
  }

  function movement(client, goal, transaction, kind, amount, version) {
    return client.query("select public.save_savings_movement('create', $1, $2, $3::jsonb, $4) as goal", [
      goal, transaction, { kind, amount_baisa: amount, effective_on: date, description: kind }, version,
    ]);
  }

  function budget(client, cap, version) {
    return client.query("select public.save_budget_limit($1, null, $2, $3)::text as month", [month, cap, version]);
  }

  await admin.query("insert into auth.users (id) values ($1)", [user]);
  try {
    await start(first);
    await first.query("select public.ensure_profile()");
    await first.query("select public.finalize_workspace_setup($1::jsonb, '0')", [{
      opening_date: date,
      accounts: [
        { name: "Bank Nizwa", account_type: "bank", amount_baisa: "100000" },
        { name: "Bank Muscat", account_type: "bank", amount_baisa: "0" },
      ],
      obligations: [], savings: [],
    }]);
    for (const [goal, name, version] of [[firstGoal, "First goal", "1"], [secondGoal, "Second goal", "2"]]) {
      await first.query("select public.save_savings_goal('create', $1, $2::jsonb, $3)", [
        goal, { name, started_on: date }, version,
      ]);
    }
    await first.query("commit");

    await race(
      () => movement(first, firstGoal, initial, "savings_allocate", "10000", "3"),
      () => movement(second, firstGoal, initial, "savings_allocate", "10000", "3"),
      async (result) => assert.equal((await result).rows[0].goal, firstGoal),
    );

    await race(
      () => movement(first, firstGoal, randomUUID(), "savings_allocate", "60000", "4"),
      () => movement(second, secondGoal, randomUUID(), "savings_allocate", "60000", "4"),
      async (result) => assert.rejects(result, { code: "PT409" }),
    );
    await start(second);
    await assert.rejects(movement(second, secondGoal, randomUUID(), "savings_allocate", "60000", "5"), { code: "P8003" });
    await second.query("rollback");

    await race(
      () => movement(first, firstGoal, randomUUID(), "savings_release", "40000", "5"),
      () => movement(second, firstGoal, randomUUID(), "savings_release", "40000", "5"),
      async (result) => assert.rejects(result, { code: "PT409" }),
    );
    await start(second);
    await assert.rejects(movement(second, firstGoal, randomUUID(), "savings_release", "40000", "6"), { code: "P8001" });
    await second.query("rollback");

    await race(
      () => budget(first, "30000", "6"),
      () => budget(second, "40000", "6"),
      async (result) => assert.rejects(result, { code: "PT409" }),
    );
    await start(first);
    assert.equal((await budget(first, "30000", "6")).rows[0].month, month);
    const { rows: [{ data }] } = await first.query("select public.get_savings_workspace($1) as data", [firstGoal]);
    assert.equal(data.data_version, "7");
    assert.equal(data.cash_baisa, "100000");
    assert.equal(data.allocated_baisa, "30000");
    assert.equal(data.available_baisa, "70000");
    assert.equal(data.transactions.length, 3);
    const { rows: [{ budget: finalBudget }] } = await first.query("select public.get_budget_workspace($1) as budget", [month]);
    assert.equal(finalBudget.overall.limit_baisa, "30000");
    assert.equal(finalBudget.overall.spent_baisa, "0");
    await first.query("commit");
  } finally {
    await first.query("rollback");
    if (competing) await competing.catch(() => {});
    await second.query("rollback");
    for (const table of ["financial_transactions", "budget_category_limits", "budgets", "savings_goals",
      "categories", "financial_accounts", "profiles"]) {
      await admin.query("delete from finance_private." + table + " where user_id = $1", [user]);
    }
    await admin.query("delete from auth.users where id = $1", [user]);
  }
}
