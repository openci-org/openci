import assert from "node:assert/strict";
import { test } from "node:test";
import { requireGoogleSignup } from "../../lib/functions/auth_signup_policy.js";

async function registerWithGoogle(email) {
  await requireGoogleSignup.run({
    additionalUserInfo: { providerId: "google.com" },
    data: { email },
  });
}

test("restricts creation only, leaving existing password sign-ins unaffected", () => {
  assert.equal(
    requireGoogleSignup.__endpoint.blockingTrigger.eventType,
    "providers/cloud.auth/eventTypes/user.beforeCreate",
  );
});

for (const providerId of ["google.com", "apple.com"]) {
  test(`allows a new ${providerId} user`, async () => {
    await requireGoogleSignup.run({ additionalUserInfo: { providerId } });
  });
}

test("accepts Apple's private relay address during initial registration", async () => {
  await requireGoogleSignup.run({
    additionalUserInfo: { providerId: "apple.com" },
    data: { email: "example@privaterelay.appleid.com" },
  });
});

test("applies the existing signup restriction when an Apple user shares their email", async () => {
  await assert.rejects(
    async () =>
      requireGoogleSignup.run({
        additionalUserInfo: { providerId: "apple.com" },
        data: { email: "exampleuser.12345@gmail.com" },
      }),
    { code: "permission-denied" },
  );
});

for (const email of ["exampleuser.12345@gmail.com", "ExampleUser.01234@GMAIL.COM"]) {
  test(`rejects new Google signup for ${email}`, async () => {
    await assert.rejects(registerWithGoogle(email), { code: "permission-denied" });
  });
}

for (const email of [
  "exampleuser12345@gmail.com",
  "exampleuser.1234@gmail.com",
  "exampleuser.123456@gmail.com",
  "first.last.12345@gmail.com",
  "exampleuser.12345@example.com",
  "exampleuser.12345@gmail.com.example.org",
]) {
  test(`allows new Google signup for ${email}`, async () => {
    await registerWithGoogle(email);
  });
}

for (const providerId of ["password", "emailLink", "anonymous", "github.com", undefined]) {
  test(`rejects new accounts from ${providerId ?? "missing provider"}`, async () => {
    await assert.rejects(
      async () => requireGoogleSignup.run({ additionalUserInfo: { providerId } }),
      { code: "permission-denied" },
    );
  });
}

test("does not infer Google ownership from an email address or user profile", async () => {
  await assert.rejects(
    async () =>
      requireGoogleSignup.run({
        data: { email: "user@gmail.com", providerData: [{ providerId: "google.com" }] },
      }),
    { code: "permission-denied" },
  );
});
