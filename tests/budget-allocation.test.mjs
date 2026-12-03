import assert from "node:assert/strict";
import * as nodeModule from "node:module";
import { test } from "node:test";

const setupModel = new URL("../src/features/setup/model.ts", import.meta.url).href;

function resolve(specifier, context, nextResolve) {
  return nextResolve(specifier === "@/features/setup/model" ? setupModel : specifier, context);
}

if (nodeModule.registerHooks) {
  nodeModule.registerHooks({ resolve });
} else {
  nodeModule.register("data:text/javascript," + encodeURIComponent(
    `const setupModel = ${JSON.stringify(setupModel)}; export ${resolve.toString()}`,
  ));
}

const { budgetAllocationBalance, findDashboardBudgetCategory } = await import("../src/features/budget/model.ts");

const overall = { limit_baisa: "47000", spent_baisa: "100", remaining_baisa: "46900" };
const food = {
  id: "10000000-0000-4000-8000-000000000001", name: "الطعام والمشروبات", is_archived: false,
  limit_baisa: "30000", spent_baisa: "100", remaining_baisa: "29900",
};
const bills = {
  id: "10000000-0000-4000-8000-000000000002", name: "الفواتير", is_archived: false,
  limit_baisa: "4500", spent_baisa: "0", remaining_baisa: "4500",
};

test("unallocated budget is independent of expenses and uses limits in integer baisa", () => {
  assert.equal(budgetAllocationBalance(overall, [food, bills]), "12500");
  assert.equal(budgetAllocationBalance(
    { ...overall, spent_baisa: "0", remaining_baisa: "47000" },
    [{ ...food, spent_baisa: "0", remaining_baisa: "30000" }, bills],
  ), "12500");
  assert.equal(budgetAllocationBalance(
    { ...overall, limit_baisa: "9223372036854775807" },
    [{ ...food, limit_baisa: "9223372036854775806" }, { ...bills, limit_baisa: "1" }],
  ), "0");
});

test("allocation distinguishes fully assigned, overallocated, zero, and unset overall limits", () => {
  assert.equal(budgetAllocationBalance({ ...overall, limit_baisa: "34500" }, [food, bills]), "0");
  assert.equal(budgetAllocationBalance({ ...overall, limit_baisa: "34499" }, [food, bills]), "-1");
  assert.equal(budgetAllocationBalance({ ...overall, limit_baisa: "0" }, []), "0");
  assert.equal(budgetAllocationBalance({ ...overall, limit_baisa: null }, [food, bills]), null);
  assert.equal(budgetAllocationBalance(overall, [{ ...food, is_archived: true }, { ...bills, limit_baisa: null }]), "17000");
});

test("dashboard uses the selected ID with its current-month name and remaining amount", () => {
  const renamed = { ...food, name: "الطعام", remaining_baisa: "-100" };
  assert.equal(findDashboardBudgetCategory([bills, food], food.id)?.remaining_baisa, "29900");
  assert.equal(findDashboardBudgetCategory([bills, renamed], food.id), renamed);
  assert.equal(findDashboardBudgetCategory([{ ...food, limit_baisa: "0" }], food.id)?.limit_baisa, "0");
  assert.equal(findDashboardBudgetCategory([{ ...food, limit_baisa: null }, bills], food.id), undefined);
  assert.equal(findDashboardBudgetCategory([bills], food.id), undefined);
  assert.equal(findDashboardBudgetCategory([bills, food], null), undefined);
});
