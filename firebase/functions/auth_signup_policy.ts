import { beforeUserCreated, HttpsError } from "firebase-functions/v2/identity";
import { apiServiceAccount } from "./function_identity.js";

// Existing Identity Platform registrations refer to this trigger by name.
export const requireGoogleSignup = beforeUserCreated(
  { region: "asia-northeast1", serviceAccount: apiServiceAccount },
  (event) => {
    const providerId = event.additionalUserInfo?.providerId;
    if (providerId !== "google.com" && providerId !== "apple.com") {
      throw new HttpsError("permission-denied", "Create your account with Google or Apple.");
    }
    if (/^[a-z]+\.[0-9]{5}@gmail\.com$/i.test(event.data?.email ?? "")) {
      throw new HttpsError("permission-denied", "Please contact support to create your account.");
    }
  },
);
