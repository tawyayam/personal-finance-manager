import type { Metadata } from "next";
import { AccountsScreen } from "@/features/core/account-screens";
import { workspaceRoutes } from "@/lib/workspace-routes";

export const metadata: Metadata = { title: workspaceRoutes.accounts.label };

export default AccountsScreen;
