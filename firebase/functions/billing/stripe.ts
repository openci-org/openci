import Stripe from "stripe";
import {
  BillingError,
  id,
  pending,
  terminal,
  type CheckoutIntent,
  type CustomerIntent,
} from "./model.js";
import { returnUrl, type BillingConfig } from "./config.js";

const retryWindow = 23 * 60 * 60;
function verify(condition: unknown): asserts condition {
  if (!condition) throw new BillingError("unavailable", "billing_unavailable");
}
function validateSession(intent: CheckoutIntent, session: Stripe.Checkout.Session) {
  verify(
    session.id &&
      session.mode === "subscription" &&
      session.ui_mode === "hosted_page" &&
      session.livemode === intent.livemode &&
      id(session.customer) === intent.stripeCustomerId &&
      session.client_reference_id === intent.teamId &&
      session.metadata?.team_id === intent.teamId &&
      session.metadata?.checkout_creation_key === intent.idempotencyKey &&
      session.success_url === intent.successUrl &&
      session.cancel_url === intent.cancelUrl &&
      (!intent.stripeCheckoutSessionId || session.id === intent.stripeCheckoutSessionId),
  );
}

function validateItems(intent: CheckoutIntent, session: Stripe.Checkout.Session) {
  const items = session.line_items;
  verify(
    items &&
      !items.has_more &&
      items.data.length === 1 &&
      items.data[0].quantity === 1 &&
      items.data[0].price?.id === intent.stripePriceId,
  );
}

export function stripeRedirect(value: string | null, portal = false): string {
  if (!value) throw pending();
  const url = new URL(value);
  const hasSessionPath = portal
    ? url.pathname.startsWith("/p/session/") && url.pathname.length > "/p/session/".length
    : /^\/[cg]\/pay\/[^/]/.test(url.pathname);
  const hasPortalQuerySession =
    portal && url.pathname === "/p/session" && url.searchParams.get("secret")?.trim();
  if (
    url.protocol !== "https:" ||
    url.username ||
    url.password ||
    url.port ||
    url.hostname !== (portal ? "billing.stripe.com" : "checkout.stripe.com") ||
    (!hasSessionPath && !hasPortalQuerySession)
  )
    throw pending();
  return value;
}

export class StripeBilling {
  constructor(
    readonly client: Stripe,
    readonly config: BillingConfig,
  ) {}

  async customerIfPresent(teamId: string, customerId: string) {
    const customer = await this.client.customers.retrieve(customerId);
    verify(customer.id === customerId);
    if (customer.deleted) return null;
    verify(customer.livemode === this.config.livemode && customer.metadata.team_id === teamId);
    return customer;
  }

  async ownedCustomer(teamId: string, customerId: string) {
    const customer = await this.customerIfPresent(teamId, customerId);
    verify(customer);
    return customer;
  }

  async createCustomer(intent: CustomerIntent, now: number) {
    if (intent.livemode !== this.config.livemode || now < Number(intent.createdAt)) throw pending();
    let customer: Stripe.Customer;
    if (now + 10 < Number(intent.createdAt) + retryWindow) {
      customer = await this.client.customers.create(
        { metadata: { team_id: intent.teamId } },
        { idempotencyKey: intent.idempotencyKey },
      );
    } else {
      // Never issue a new POST after Stripe can forget an idempotency key.
      const escaped = intent.teamId.replace(/\\/g, "\\\\").replace(/"/g, '\\"');
      const found = await this.client.customers.search({
        query: `metadata["team_id"]:"${escaped}"`,
        limit: 2,
      });
      if (found.has_more || found.data.length !== 1) throw pending();
      customer = found.data[0];
    }
    verify(
      customer.id &&
        customer.livemode === intent.livemode &&
        customer.metadata.team_id === intent.teamId,
    );
    return customer;
  }

  async existingSession(intent: CheckoutIntent) {
    if (!intent.stripeCheckoutSessionId) throw pending();
    const session = await this.client.checkout.sessions.retrieve(intent.stripeCheckoutSessionId, {
      expand: ["line_items"],
    });
    validateSession(intent, session);
    validateItems(intent, session);
    verify(session.status && ["open", "complete", "expired"].includes(session.status));
    return session;
  }

  async noSubscription(customerId: string) {
    let count = 0;
    for await (const subscription of this.client.subscriptions.list({
      customer: customerId,
      status: "all",
      limit: 100,
    })) {
      verify(
        count < 1000 &&
          subscription.id &&
          id(subscription.customer) === customerId &&
          subscription.livemode === this.config.livemode,
      );
      if (!terminal(subscription.status))
        throw new BillingError("failed-precondition", "subscription_exists");
      count++;
    }
  }

  async ended(intent: CheckoutIntent, session: Stripe.Checkout.Session) {
    validateSession(intent, session);
    if (
      session.status === "expired" &&
      session.payment_status === "unpaid" &&
      !session.subscription
    )
      return;
    const subscriptionId = id(session.subscription);
    if (session.status === "complete" && subscriptionId) {
      const subscription = await this.client.subscriptions.retrieve(subscriptionId);
      verify(
        subscription.id === subscriptionId &&
          id(subscription.customer) === intent.stripeCustomerId &&
          subscription.livemode === intent.livemode &&
          subscription.metadata.team_id === intent.teamId,
      );
      if (!terminal(subscription.status))
        throw new BillingError("failed-precondition", "subscription_exists");
      return;
    }
    throw pending();
  }

  async portal(teamId: string, customerId: string) {
    const config = await this.client.billingPortal.configurations.retrieve(this.config.portalId);
    const features = config.features;
    verify(
      config.id === this.config.portalId &&
        config.active &&
        config.livemode === this.config.livemode &&
        features.invoice_history.enabled &&
        features.payment_method_update.enabled &&
        !features.subscription_update.enabled &&
        !config.login_page?.enabled &&
        (!features.subscription_cancel.enabled ||
          (features.subscription_cancel.mode === "at_period_end" &&
            features.subscription_cancel.proration_behavior === "none")),
    );
    const return_url = returnUrl(this.config, teamId, "portal");
    const session = await this.client.billingPortal.sessions.create({
      customer: customerId,
      configuration: config.id,
      return_url,
    });
    verify(
      session.id &&
        session.customer === customerId &&
        id(session.configuration) === config.id &&
        session.return_url === return_url &&
        session.livemode === this.config.livemode,
    );
    return stripeRedirect(session.url, true);
  }
}
