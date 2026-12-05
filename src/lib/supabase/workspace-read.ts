import "server-only";

import { redirect } from "next/navigation";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser, type createAuthClient } from "./server";

type AuthClient = ReturnType<typeof createAuthClient>;

export async function readGoogleWorkspace<T>(read: (client: AuthClient, verifiedUser: Promise<string>) => PromiseLike<T>) {
  const config = getAuthConfig();
  if (!config) redirect("/login");

  const client = await createRequestAuthClient(config);
  const verifiedUser = getGoogleSessionUser(client).then((subject) => {
    if (!subject) redirect("/login");
    return subject;
  });

  // Read-only RPCs enforce workspace access in the database. The page also waits for its session check.
  const [result, subject] = await Promise.all([read(client, verifiedUser), verifiedUser]);
  return { result, subject };
}
