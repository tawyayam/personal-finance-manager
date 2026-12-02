import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import * as nodeModule from "node:module";
import { test } from "node:test";

const origin = "http://localhost:3000";
const owner = "10000000-0000-4000-8000-000000000001";
const session = Symbol.for("finance.backup-size-test.session");
const authStub = `
  export const getAuthConfig = () => ({ appUrl: ${JSON.stringify(origin)} });
  export const createRequestAuthClient = async () => globalThis[Symbol.for("finance.backup-size-test.session")];
  export const getGoogleSessionUser = async (client) => client ? ${JSON.stringify(owner)} : null;
`;

// Resolve the app's TypeScript aliases and replace only the route's hosted-service client.
const route = new URL("../src/app/api/workspace-backup/route.ts", import.meta.url).href;
const src = new URL("../src/", import.meta.url).href;
const authStubUrl = "data:text/javascript," + encodeURIComponent(authStub);
function resolve(specifier, context, nextResolve) {
  if (context.parentURL === route && specifier === "@/lib/supabase/server") {
    return { url: authStubUrl, shortCircuit: true };
  }
  if (specifier.startsWith("@/") && context.parentURL?.startsWith(src)) {
    return nextResolve(new URL(specifier.slice(2) + ".ts", src).href, context);
  }
  return nextResolve(specifier, context);
}

if (nodeModule.registerHooks) {
  nodeModule.registerHooks({ resolve });
} else {
  const resolver = `
    const [route, src, authStubUrl] = ${JSON.stringify([route, src, authStubUrl])};
    export ${resolve.toString()}
  `;
  nodeModule.register("data:text/javascript," + encodeURIComponent(resolver), import.meta.url);
}
const { GET, POST } = await import(route);
const { backupBucket, backupCollectionNames, backupMaxBytes, backupSchema } = await import("../src/features/backup/model.ts");

const openingDate = "2026-11-01";
const account = "10000000-0000-4000-8000-000000000002";
const category = "10000000-0000-4000-8000-000000000003";
const timestamp = openingDate + "T00:00:00Z";

function backupOfSize(size) {
  const backup = {
    format_version: 1, opening_date: openingDate,
    financial_accounts: [{
      id: account, name: "حساب", account_type: "bank", opening_date: openingDate,
      opening_amount_baisa: "9007199254740993", created_at: timestamp, deactivated_on: null,
    }],
    categories: [{ id: category, name: "دخل", kind: "income", is_archived: false }],
    obligations: [], savings_goals: [], budgets: [], budget_category_limits: [],
    financial_transactions: [], transaction_revisions: [],
  };
  const sample = {
    id: "20000000-0000-4000-8000-000000000000", kind: "income", amount_baisa: "1",
    effective_on: openingDate, description: "دفعة", notes: "م".repeat(1000),
    source_account_id: null, destination_account_id: account, category_id: category,
    obligation_id: null, goal_id: null, voided_at: null,
  };
  const baseSize = Buffer.byteLength(JSON.stringify(backup));
  const rowSize = Buffer.byteLength(JSON.stringify(sample)) + 1;
  const count = Math.floor((size - baseSize + 1) / rowSize);
  for (let index = 0; index < count; index++) {
    const id = "20000000-0000-4000-8000-" + index.toString(16).padStart(12, "0");
    backup.financial_transactions.push({ ...sample, id });
  }
  const extra = size - (baseSize + count * rowSize - 1);
  backup.financial_transactions.at(-1).notes += "a".repeat(extra);
  assert.equal(Buffer.byteLength(JSON.stringify(backup)), size);
  return backup;
}

function post(body, requestOrigin = origin) {
  return POST(new Request(origin + "/api/workspace-backup", {
    method: "POST", headers: { Origin: requestOrigin }, body: JSON.stringify(body),
  }));
}

function installSession(t, backup) {
  let staged;
  const calls = [];
  const previewDigest = "a".repeat(64);
  const counts = Object.fromEntries(backupCollectionNames.map((name) => [name, backup[name].length]));
  const stage = (bytes) => { staged = bytes; };
  globalThis[session] = {
    async rpc(name, args) {
      calls.push(name);
      if (name === "export_workspace_backup") return { data: backup };
      assert.deepEqual(args.payload, backup);
      if (name === "preview_workspace_backup") {
        return { data: {
          workspace_version: "5", digest: previewDigest,
          current: { opening_date: openingDate, counts }, incoming: { opening_date: openingDate, counts },
        } };
      }
      assert.equal(name, "restore_workspace_backup");
      assert.deepEqual({
        expected_version: args.expected_version, preview_digest: args.preview_digest, confirmed: args.confirmed,
      }, { expected_version: "5", preview_digest: previewDigest, confirmed: true });
      return { data: { workspace_version: "6", already_restored: false } };
    },
    storage: {
      from(bucket) {
        assert.equal(bucket, backupBucket);
        return {
          remove: async (paths) => {
            assert.deepEqual(paths, [owner + "/restore.json"]);
            calls.push("remove");
            return { error: null };
          },
          createSignedUploadUrl: async (path) => {
            assert.equal(path, owner + "/restore.json");
            calls.push("sign");
            return { data: { signedUrl: "https://storage.example/restore" } };
          },
          download: (path) => {
            assert.equal(path, owner + "/restore.json");
            return { asStream: async () => ({ data: new ReadableStream({
              start(controller) {
                controller.enqueue(staged.subarray(0, 1024));
                controller.enqueue(staged.subarray(1024));
                controller.close();
              },
            }) }) };
          },
        };
      },
    },
  };
  t.after(() => { delete globalThis[session]; });
  return { stage, calls };
}

test("a complete export at the UTF-8 byte limit can be previewed and confirmed without losing data", async (t) => {
  const backup = backupOfSize(backupMaxBytes);
  const { stage, calls } = installSession(t, backup);
  const exported = await GET();
  assert.equal(exported.status, 200);
  assert.match(exported.headers.get("Content-Disposition"), /^attachment;/);
  assert.equal(exported.headers.get("Cache-Control"), "private, no-store");
  const bytes = Buffer.from(await exported.arrayBuffer());
  assert.equal(bytes.byteLength, backupMaxBytes);
  assert.deepEqual(backupSchema.parse(JSON.parse(bytes.toString("utf8"))), backup);
  assert.equal((await post({ operation: "upload", size: bytes.byteLength })).status, 200);
  stage(bytes);
  assert.equal((await post({ operation: "preview", fileDigest: "b".repeat(64) })).status, 409);
  const fileDigest = createHash("sha256").update(bytes).digest("hex");
  const preview = await post({ operation: "preview", fileDigest });
  assert.equal(preview.status, 200);
  const { workspace_version: workspaceVersion, digest: previewDigest } = await preview.json();
  const restore = { operation: "restore", fileDigest, workspaceVersion, previewDigest };
  assert.equal((await post({ ...restore, confirmed: false })).status, 400);
  assert.equal((await post({ ...restore, confirmed: true }, "https://other.example")).status, 403);
  const result = await post({ ...restore, confirmed: true });
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), { workspace_version: "6", already_restored: false });
  assert.deepEqual(calls, ["export_workspace_backup", "remove", "sign", "preview_workspace_backup", "restore_workspace_backup"]);
});

test("one UTF-8 byte over the limit yields an error and never creates a download or reaches restore", async (t) => {
  const backup = backupOfSize(backupMaxBytes + 1);
  const { stage, calls } = installSession(t, backup);
  assert.ok(JSON.stringify(backup).length < backupMaxBytes, "Arabic makes bytes exceed the character count");
  const exported = await GET();
  assert.equal(exported.status, 413);
  assert.equal(exported.headers.get("Content-Disposition"), null);
  assert.equal(exported.headers.get("Cache-Control"), "private, no-store");
  assert.match((await exported.json()).message, /النسخة الاحتياطية لمساحة العمل.*16 ميبيبايت.*لا يمكن تصديرها.*مسؤول التطبيق/);
  assert.equal((await post({ operation: "upload", size: backupMaxBytes + 1 })).status, 400);
  stage(Buffer.from(JSON.stringify(backup)));
  assert.equal((await post({ operation: "preview", fileDigest: "a".repeat(64) })).status, 413);
  assert.deepEqual(calls, ["export_workspace_backup"]);
});

test("backup routes still require an authenticated session", async () => {
  assert.equal((await GET()).status, 401);
  assert.equal((await post({ operation: "upload", size: 1 })).status, 401);
});
