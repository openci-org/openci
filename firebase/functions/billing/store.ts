import { randomUUID } from "node:crypto";
import type { DataConnect } from "firebase-admin/data-connect";
import * as sdk from "@openci/billing-admin";
import {
  BillingError,
  type BillingContext,
  type CheckoutIntent,
  type CustomerIntent,
  type Period,
} from "./model.js";

export class BillingStore {
  constructor(readonly dc: DataConnect) {}
  async context(teamId: string, userId: string): Promise<BillingContext> {
    try {
      return (await sdk.getBillingContext(this.dc, { teamId, userId })).data;
    } catch {
      if (!(await sdk.getBillingMembership(this.dc, { teamId, userId })).data.member)
        throw new BillingError("permission-denied", "forbidden");
      throw new Error("Billing context unavailable");
    }
  }
  async cardSetup(teamId: string) {
    return (await sdk.getBillingCardSetup(this.dc, { teamId })).data.setup;
  }
  async recordCardConsent(input: sdk.RecordBillingCardConsentVariables) {
    await sdk.recordBillingCardConsent(this.dc, input);
  }
  async resolveCardSetup(input: sdk.ResolveBillingCardSetupVariables) {
    return (await sdk.resolveBillingCardSetup(this.dc, input)).data.updated;
  }
  async confirmCardReady(teamId: string, sessionId: string, livemode: boolean) {
    await sdk.confirmBillingCardReady(this.dc, { teamId, sessionId, livemode });
  }
  async createCustomer(teamId: string, userId: string, livemode: boolean, now: number) {
    await sdk.createBillingCustomerCreation(this.dc, {
      teamId,
      userId,
      livemode,
      idempotencyKey: randomUUID(),
      createdAt: String(now),
    });
  }
  async recordCustomer(intent: CustomerIntent, stripeCustomerId: string) {
    await sdk.recordBillingCustomer(this.dc, {
      teamId: intent.teamId,
      idempotencyKey: intent.idempotencyKey,
      livemode: intent.livemode,
      stripeCustomerId,
    });
  }
  async closeCheckout(intent: CheckoutIntent, stripeCheckoutSessionId: string, now: number) {
    await sdk.closeBillingCheckoutCreation(this.dc, {
      teamId: intent.teamId,
      idempotencyKey: intent.idempotencyKey,
      stripeCustomerId: intent.stripeCustomerId,
      livemode: intent.livemode,
      stripeCheckoutSessionId,
      closedAt: String(now),
    });
  }
  async customer(stripeCustomerId: string, livemode: boolean) {
    return (await sdk.getBillingCustomerByStripeId(this.dc, { stripeCustomerId, livemode })).data
      .customer;
  }
  async ensurePeriod(period: Period) {
    let stored = (await sdk.getBillingPeriod(this.dc, { teamId: period.teamId, id: period.id }))
      .data.period;
    if (!stored) {
      try {
        await sdk.createBillingPeriod(this.dc, period);
      } catch {
        /* Resolve duplicate/lost response by reading. */
      }
      stored = (await sdk.getBillingPeriod(this.dc, { teamId: period.teamId, id: period.id })).data
        .period;
    }
    if (
      !stored ||
      Object.entries(period).some(
        ([key, value]) => (stored![key as keyof Period] ?? null) !== value,
      )
    )
      throw new Error("Billing period does not match its definition");
  }
  async currentMonthlyUsage(teamId: string, now: number) {
    const japanDate = new Date(now + 9 * 60 * 60 * 1000);
    const month = japanDate.toISOString().slice(0, 7);
    const usage = (await sdk.getTeamMonthlyUsage(this.dc, { teamId, month: month + "-01" })).data
      .statement;
    if (
      !usage ||
      typeof usage !== "object" ||
      !("teamId" in usage) ||
      usage.teamId !== teamId ||
      !("month" in usage) ||
      usage.month !== month ||
      !("billableMinutes" in usage) ||
      typeof usage.billableMinutes !== "string" ||
      !/^\d+$/.test(usage.billableMinutes) ||
      !("amountJpyTaxIncluded" in usage) ||
      typeof usage.amountJpyTaxIncluded !== "string" ||
      !/^\d+$/.test(usage.amountJpyTaxIncluded)
    )
      throw new Error("Invalid monthly usage response");
    const nextMonth = new Date(
      Date.UTC(japanDate.getUTCFullYear(), japanDate.getUTCMonth() + 1, 1),
    );
    return {
      month,
      billableMinutes: usage.billableMinutes,
      amountJpyTaxIncluded: usage.amountJpyTaxIncluded,
      nextInvoiceDate: nextMonth.toISOString().slice(0, 10),
    };
  }
  async deleted(teamId: string, userId: string) {
    return !!(await sdk.getBillingTeamDeletion(this.dc, { teamId, userId })).data.receipt;
  }
  async deleteTeam(teamId: string, userId: string, livemode: boolean, context: BillingContext) {
    await sdk.deleteBillingTeam(this.dc, {
      teamId,
      userId,
      livemode,
      expectedCustomerCreationKey: context.customer?.idempotencyKey ?? null,
      expectedStripeCustomerId: context.customer?.stripeCustomerId ?? null,
      expectedStripeRevision: context.stripe?.revision ?? null,
    });
  }
}
