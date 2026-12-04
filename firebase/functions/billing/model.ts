import type * as sdk from "@openci/billing-admin";

export type BillingContext = sdk.GetBillingContextData;
export type CustomerIntent = NonNullable<BillingContext["customer"]>;
export type CheckoutIntent = NonNullable<BillingContext["checkout"]>;
export type Period = NonNullable<sdk.GetBillingPeriodData["period"]>;

export class BillingError extends Error {
  constructor(
    readonly code: "invalid-argument" | "permission-denied" | "failed-precondition" | "unavailable",
    readonly reason: string,
  ) {
    super(reason);
  }
}

export const pending = () => new BillingError("failed-precondition", "payment_pending");
export const terminal = (status: string) => ["canceled", "incomplete_expired"].includes(status);
export function id(value: string | { id: string } | null | undefined): string | undefined {
  return typeof value === "string" ? value : value?.id;
}
