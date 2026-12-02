import assert from "node:assert/strict";
import * as nodeModule from "node:module";
import { test } from "node:test";

function resolve(specifier, context, nextResolve) {
  return nextResolve(specifier === "next/headers" ? "next/headers.js" : specifier, context);
}

if (nodeModule.registerHooks) {
  nodeModule.registerHooks({ resolve });
} else {
  nodeModule.register("data:text/javascript," + encodeURIComponent(`export ${resolve.toString()}`));
}

const { getGoogleAccountIdentity, getGoogleSessionUser } = await import("../src/lib/supabase/server.ts");

function session(claims, error = null) {
  return { auth: { getClaims: async () => ({ data: claims ? { claims } : null, error }) } };
}

const googleClaims = {
  sub: "test-account-a",
  role: "authenticated",
  is_anonymous: false,
  app_metadata: { provider: "google" },
  amr: [{ method: "oauth" }],
};

test("account identity is read separately from each verified session", async () => {
  const alice = session({
    ...googleClaims,
    email: "alice@example.test",
    user_metadata: { avatar_url: "https://lh3.googleusercontent.com/a/alice" },
  });
  const bob = session({
    ...googleClaims,
    sub: "test-account-b",
    email: "bob@example.test",
    user_metadata: { picture: "https://lh4.googleusercontent.com/a/bob" },
  });

  const [first, second] = await Promise.all([getGoogleAccountIdentity(alice), getGoogleAccountIdentity(bob)]);
  assert.deepEqual(first, { email: "alice@example.test", avatarUrl: "https://lh3.googleusercontent.com/a/alice" });
  assert.deepEqual(second, { email: "bob@example.test", avatarUrl: "https://lh4.googleusercontent.com/a/bob" });
  assert.equal(await getGoogleSessionUser(bob), "test-account-b");
  assert.deepEqual(await getGoogleAccountIdentity(alice), first);
});

test("missing and invalid photo URLs leave the neutral avatar available", async () => {
  for (const avatar_url of [undefined, 123, "http://lh3.googleusercontent.com/a/photo",
    "https://lh3.googleusercontent.com.example.test/a/photo", "https://lh3.googleusercontent.com:8443/a/photo",
    "https://user@lh3.googleusercontent.com/a/photo", "data:image/svg+xml,photo"]) {
    const identity = await getGoogleAccountIdentity(session({
      ...googleClaims, email: "alice@example.test", user_metadata: { avatar_url },
    }));
    assert.deepEqual(identity, { email: "alice@example.test", avatarUrl: null });
  }
});

test("request-supplied profile metadata cannot replace the verified email", async () => {
  const identity = await getGoogleAccountIdentity(session({
    ...googleClaims,
    email: "alice@example.test",
    user_metadata: { email: "someone-else@example.test", avatar_url: "https://example.test/avatar" },
  }));
  assert.deepEqual(identity, { email: "alice@example.test", avatarUrl: null });
});

test("anonymous, rejected, and non-Google sessions expose no identity", async () => {
  for (const client of [session(null), session(googleClaims, new Error("Unverified session")),
    session({ ...googleClaims, is_anonymous: true }),
    session({ ...googleClaims, app_metadata: { provider: "email" } }),
    session({ ...googleClaims, amr: [{ method: "password" }] })]) {
    assert.equal(await getGoogleAccountIdentity(client), null);
    assert.equal(await getGoogleSessionUser(client), null);
  }
});
