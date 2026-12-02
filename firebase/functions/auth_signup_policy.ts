import { beforeUserCreated, HttpsError } from "firebase-functions/v2/identity";
import { apiServiceAccount } from "./function_identity.js";

// Keep the deployed trigger name so existing Identity Platform registrations
// receive the new policy. Existing password accounts can still sign in.
export const requireGoogleSignup = beforeUserCreated(
  { region: "asia-northeast1", serviceAccount: apiServiceAccount },
  (event) => {
    const providerId = event.additionalUserInfo?.providerId;
    if (providerId !== "google.com" && providerId !== "apple.com") {
      throw new HttpsError("permission-denied", "Create your account with Google or Apple.");
    }
  },
);
