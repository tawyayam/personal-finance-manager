import assert from "node:assert/strict";
import { setTimeout } from "node:timers/promises";

// Use three independent connections to a disposable migrated PostgreSQL database.
export async function verifyBackupConcurrency(admin, first, second) {
  const { rows: [{ id, opening }] } = await admin.query(
    "select gen_random_uuid() as id, ((now() at time zone 'Asia/Muscat')::date - 1)::text as opening",
  );
  const claims = JSON.stringify({
    sub: id, role: "authenticated", is_anonymous: false,
    app_metadata: { provider: "google" }, amr: [{ method: "oauth" }],
  });
  const openingData = {
    opening_date: opening,
    accounts: [
      { name: "Bank Nizwa", account_type: "bank", amount_baisa: "100000" },
      { name: "Bank Muscat", account_type: "bank", amount_baisa: "0" },
    ],
    obligations: [], savings: [],
  };

  async function start(client) {
    await client.query("begin");
    await client.query("set local role authenticated");
    await client.query("select set_config('request.jwt.claims',$1,true)", [claims]);
  }
  async function scalar(client, sql, args) {
    return (await client.query(sql, args)).rows[0].result;
  }
  async function waitForLock(pid) {
    const deadline = Date.now() + 5000;
    while (Date.now() < deadline) {
      const { rows: [activity] } = await admin.query("select wait_event_type from pg_stat_activity where pid = $1", [pid]);
      if (activity?.wait_event_type === "Lock") return;
      await setTimeout(30);
    }
    assert.fail("Competing request did not wait on the profile lock");
  }
  const exportBackup = (client) => scalar(client, "select public.export_workspace_backup() as result");
  const preview = (client, file) => scalar(client, "select public.preview_workspace_backup($1) as result", [file]);
  const restore = (client, file, ticket) => scalar(client,
    "select public.restore_workspace_backup($1,$2,$3,true) as result", [file, ticket.workspace_version, ticket.digest]);
  const rename = (client, account, name, version) => scalar(client,
    "select public.save_core_account('details',$1,$2,$3) as result", [account, { name, account_type: "bank" }, version]);

  await admin.query("insert into auth.users (id) values ($1)", [id]);
  await admin.query("insert into finance_private.profiles (user_id) values ($1) on conflict do nothing", [id]);
  const { rows: [{ pid }] } = await second.query("select pg_backend_pid() as pid");
  let pending;
  try {
    await start(first);
    await first.query("select public.finalize_workspace_setup($1,'0')", [openingData]);
    const original = await exportBackup(first);
    const account = original.financial_accounts.find(({ name }) => name === "Bank Nizwa").id;
    await rename(first, account, "Before Restore", "1");
    const ticket = await preview(first, original);
    await first.query("commit");

    await start(first);
    await start(second);
    assert.deepEqual(await restore(first, original, ticket), { already_restored: false, workspace_version: "3" });
    pending = restore(second, original, ticket);
    pending.catch(() => {});
    await waitForLock(pid);
    await first.query("commit");
    assert.deepEqual(await pending, { already_restored: true, workspace_version: "3" });
    await second.query("commit");

    await start(first);
    await rename(first, account, "Different Again", "3");
    const newTicket = await preview(first, original);
    await first.query("commit");
    await start(first);
    await start(second);
    await rename(first, account, "Concurrent Ordinary Write", newTicket.workspace_version);
    pending = restore(second, original, newTicket);
    pending.catch(() => {});
    await waitForLock(pid);
    await first.query("commit");
    await assert.rejects(pending, { code: "PT409" });
    await second.query("rollback");

    await start(first);
    const lastTicket = await preview(first, original);
    await first.query("commit");
    await start(first);
    await start(second);
    assert.equal((await restore(first, original, lastTicket)).already_restored, false);
    pending = rename(second, account, "Stale Concurrent Write", lastTicket.workspace_version);
    pending.catch(() => {});
    await waitForLock(pid);
    await first.query("commit");
    await assert.rejects(pending, { code: "PT409" });
    await second.query("rollback");

    await start(first);
    assert.deepEqual(await exportBackup(first), original);
    assert.equal((await restore(first, original, ticket)).already_restored, true);
    await first.query("commit");
  } finally {
    await first.query("rollback");
    await second.query("rollback");
    await admin.query("delete from finance_private.categories where user_id=$1", [id]);
    await admin.query("delete from finance_private.financial_accounts where user_id=$1", [id]);
    await admin.query("delete from finance_private.profiles where user_id=$1", [id]);
    await admin.query("delete from auth.users where id=$1", [id]);
  }
}
