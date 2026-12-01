import assert from "node:assert/strict";
import { test } from "node:test";
import { calculateOpeningTotals, formatBaisa, openingAccountLabel, setupDraftSchema } from "../src/features/setup/model.ts";

function openingDraft() {
  const arrangement = { counterparty: "Same person", account_key: "", original_amount: "", original_on: "", due_on: "", notes: "" };
  return {
    opening_date: "2026-12-01",
    accounts: [
      { key: "nizwa", name: "Bank Nizwa", account_type: "bank", amount: "800" },
      { key: "muscat", name: "Bank Muscat", account_type: "bank", amount: "0" },
      { key: "cash", name: "Cash", account_type: "cash", amount: "200" },
    ],
    obligations: [
      { ...arrangement, key: "one", kind: "entrusted", amount: "200", account_key: "nizwa" },
      { ...arrangement, key: "two", kind: "receivable", amount: "150", original_amount: "200", original_on: "2026-01-01" },
      { ...arrangement, key: "three", kind: "payable", amount: "100" },
    ],
    savings: [{ key: "reserve", name: "Emergency funds", amount: "100", target: "500", target_on: "2027-02-01" }],
  };
}

test("opening figures and entrusted account mapping match the approved example", () => {
  const payload = setupDraftSchema.parse(openingDraft());
  assert.equal(payload.obligations[0].account_index, 1);
  assert.equal(payload.obligations[1].account_index, null);
  assert.deepEqual(calculateOpeningTotals(payload), {
    cash: "1000000", receivables: "150000", assets: "1150000",
    entrusted: "200000", payables: "100000", allocated: "100000",
    net: "850000", available: "600000", allocationLimit: "700000",
  });
});

test("OMR parsing is exact at zero, decimals and the bigint boundary", () => {
  const draft = { ...openingDraft(), obligations: [], savings: [] };
  const amounts = [
    ["0", "0"], ["0.001", "1"], ["123.4", "123400"],
    ["9007199254740.993", "9007199254740993"], ["9223372036854775.807", "9223372036854775807"],
  ];
  for (const [value, expected] of amounts) {
    draft.accounts[0].amount = value;
    assert.equal(setupDraftSchema.parse(draft).accounts[0].amount_baisa, expected);
  }
  assert.equal(formatBaisa("9223372036854775807"), "9,223,372,036,854,775.807");
  assert.equal(formatBaisa("-50"), "-0.050");
});

test("invalid amounts, ranges and Gregorian dates return errors instead of throwing", () => {
  for (const invalid of ["", "-1", "1.0001", "9223372036854775.808", "1e3", "abc"]) {
    const draft = openingDraft();
    draft.accounts[0].amount = invalid;
    draft.obligations[1].amount = invalid;
    const result = setupDraftSchema.safeParse(draft);
    assert.equal(result.success, false, invalid);
    assert.ok(result.error.issues.some((issue) => issue.path.join(".") === "accounts.0.amount"));
  }
  for (const invalid of ["2026-02-30", "0000-01-01", "Dec 1, 2026"]) {
    assert.equal(setupDraftSchema.safeParse({ ...openingDraft(), opening_date: invalid }).success, false);
  }
});

test("allocation limit excludes receivables and includes the full payable", () => {
  const draft = openingDraft();
  draft.savings[0].amount = "700";
  assert.equal(calculateOpeningTotals(setupDraftSchema.parse(draft)).available, "0");
  draft.savings[0].amount = "700.001";
  const over = setupDraftSchema.safeParse(draft);
  assert.equal(over.success, false);
  assert.deepEqual(over.error.issues[0].path, ["savings"]);

  draft.accounts.forEach((account) => { account.amount = "0"; });
  draft.savings[0].amount = "0";
  const totals = calculateOpeningTotals(setupDraftSchema.parse(draft));
  assert.equal(totals.available, "0");
  assert.equal(totals.net, "-150000");
  draft.savings[0].amount = "0.001";
  assert.equal(setupDraftSchema.safeParse(draft).success, false);
});

test("opening arrangements require a valid association and consistent original details", () => {
  const draft = openingDraft();
  draft.obligations[0].account_key = "unknown";
  draft.obligations[1].original_amount = "149.999";
  draft.obligations[2].original_on = "2026-12-02";
  const result = setupDraftSchema.safeParse(draft);
  assert.equal(result.success, false);
  assert.deepEqual(result.error.issues.map((issue) => issue.path.join(".")),
    ["obligations.0.account_key", "obligations.1.original_amount", "obligations.2.original_on"]);
});

test("accounts with the same name can be distinguished during selection and review", () => {
  const accounts = [{ name: "Bank Nizwa" }, { name: "Bank Muscat" }, { name: "Bank Nizwa" }];
  assert.deepEqual(accounts.map((_, index) => openingAccountLabel(accounts, index)),
    ["Bank Nizwa (1)", "Bank Muscat", "Bank Nizwa (2)"]);
});
