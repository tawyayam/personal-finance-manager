import "server-only";

import { notFound, redirect } from "next/navigation";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { readGoogleWorkspace } from "@/lib/supabase/workspace-read";
import { coreWorkspaceSchema, pageSize, type CoreView } from "./model";
import { transactionHistorySchema, transactionSearchSchema, type TransactionFilters } from "./transaction-search-model";

async function coreClient() {
  const config = getAuthConfig();
  if (!config) redirect("/login");
  const client = await createRequestAuthClient(config);
  const subject = await getGoogleSessionUser(client);
  if (!subject) redirect("/login");
  return { client, subject };
}

function requireWorkspaceAccess(code?: string) {
  if (code === "P5002") redirect("/setup");
  if (code === "42501" || code === "PGRST301") redirect("/login");
}

export async function loadCoreWorkspace(viewName: CoreView, recordId?: string, page = 1) {
  const { client, subject } = await coreClient();
  const { data, error } = await client.rpc("get_core_workspace", {
    view_name: viewName,
    record_id: recordId ?? null,
    page_offset: (page - 1) * pageSize,
  });
  requireWorkspaceAccess(error?.code);
  const parsed = coreWorkspaceSchema.safeParse(data);
  return !error && parsed.success ? { subject, workspace: parsed.data } : null;
}

export async function searchTransactions(filters: TransactionFilters, page: number) {
  const { result } = await readGoogleWorkspace((client) => client.rpc("search_transactions", {
    from_on: filters.from || null,
    through_on: filters.through || null,
    amount_baisa: filters.amount || null,
    account_key: filters.account || null,
    kind_key: filters.kind || null,
    category_key: filters.category || null,
    description_query: filters.q || null,
    page_offset: (page - 1) * pageSize,
  }));
  const { data, error } = result;
  requireWorkspaceAccess(error?.code);
  if (error?.code === "PT404" || error?.code === "22023") return "invalid";
  return !error ? transactionSearchSchema.safeParse(data).data ?? null : null;
}

export async function loadTransactionHistory(id: string, page: number) {
  const { client, subject } = await coreClient();
  const { data, error } = await client.rpc("get_transaction_history", {
    transaction_key: id,
    page_offset: (page - 1) * pageSize,
  });
  requireWorkspaceAccess(error?.code);
  if (error?.code === "PT404") notFound();
  const history = !error && transactionHistorySchema.safeParse(data).data;
  return history ? { subject, history } : null;
}
