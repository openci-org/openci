import type Stripe from "stripe";
import type { Billing } from "./service.js";
import { id } from "./model.js";
import { reconcileCardSession } from "./card_setup.js";

export async function receiveStripeWebhook(
  request: { method: string; rawBody: Buffer; signature?: string },
  billing: Billing,
  secret: string,
): Promise<number> {
  if (request.method !== "POST") return 405;
  if (!billing.config.enabled || !secret.startsWith("whsec_")) return 503;
  if (request.rawBody.length > 1024 * 1024) return 413;
  if (!request.signature) return 400;
  let event: Stripe.Event;
  try {
    event = billing.stripe.client.webhooks.constructEvent(
      request.rawBody,
      request.signature,
      secret,
    );
  } catch {
    return 400;
  }
  if (
    !event.id ||
    event.livemode !== billing.config.livemode ||
    event.account ||
    event.context ||
    !Number.isSafeInteger(event.created) ||
    event.created < 0
  )
    return 400;
  const object = event.data.object as {
    id?: string;
    customer?: string | { id: string } | null;
    mode?: string;
  };
  const cardCheckout =
    (event.type === "checkout.session.completed" || event.type === "checkout.session.expired") &&
    object.mode === "setup";
  if (event.type !== "customer.updated" && !cardCheckout) return 204;
  const customerId = event.type === "customer.updated" ? object.id : id(object.customer);
  if (!customerId) return 400;
  const customer = await billing.store.customer(customerId, billing.config.livemode);
  if (!customer) return 204;
  if (event.type === "customer.updated") {
    const session = await billing.cardSessionForCi(customer.teamId, event.livemode);
    if (session) await billing.store.confirmCardReady(customer.teamId, session, event.livemode);
    return 204;
  }
  const setup = await billing.store.cardSetup(customer.teamId);
  if (setup && setup.stripeCustomerId === customerId && setup.sessionId === object.id)
    await reconcileCardSession(billing.store, billing.stripe, setup);
  return 204;
}
