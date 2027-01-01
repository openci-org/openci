import Stripe from "stripe";
import { env } from "../_shared/database.ts";

export const terms = "ci-jpy1-tax-included-monthly-v1";
export type Account = {
  team_id: string;
  firebase_team_id: string | null;
  firebase_expired_session_id: string | null;
  mode: string;
  customer_id: string | null;
  creation_key: string;
  created_at: Date;
  session_id: string | null;
  registered: boolean;
};

export function check(ok: unknown): asserts ok {
  if (!ok) throw new Error("Inconsistent Stripe state");
}

function id(ref: string | { id: string } | null) {
  return typeof ref === "string" ? ref : ref?.id;
}

function redirect(url: string | null, host: string) {
  check(url && new URL(url).origin === "https://" + host);
  return url;
}

export class Cards {
  readonly stripe: Stripe;
  readonly live: boolean;
  constructor(mode: string) {
    this.live = mode === "live";
    const key = env("STRIPE_SECRET_KEY");
    check(
      (this.live || mode === "test") &&
        new RegExp("^(sk|rk)_" + mode + "_").test(key),
    );
    this.stripe = new Stripe(key, {
      httpClient: Stripe.createFetchHttpClient(),
      timeout: 6500,
      maxNetworkRetries: 0,
      telemetry: false,
    });
  }

  private returnUrl(team: string) {
    const url = new URL(env("BILLING_DASHBOARD_ORIGIN"));
    check(
      url.protocol === "https:" && !url.username && !url.password &&
        url.pathname === "/" && !url.search && !url.hash,
    );
    url.searchParams.set("billing", team);
    return url.href;
  }

  async create(a: Account) {
    // Do not POST again after Stripe may have expired the idempotency key.
    check(a.firebase_team_id === null);
    check(!a.customer_id && Date.now() - a.created_at.getTime() < 23 * 3600000);
    const customer = await this.stripe.customers.create(
      { metadata: { team_id: a.team_id } },
      { idempotencyKey: "genuineci-customer:" + a.creation_key },
    );
    check(
      customer.livemode === this.live &&
        customer.metadata.team_id === a.team_id,
    );
    return customer.id;
  }

  private async owned(a: Account) {
    check(a.customer_id);
    const c = await this.stripe.customers.retrieve(a.customer_id);
    check(
      !c.deleted && c.id === a.customer_id &&
        c.metadata.team_id === (a.firebase_team_id ?? a.team_id) &&
        c.livemode === this.live,
    );
    // Never replay the setup intent of an imported account. The Portal may
    // have replaced its original payment method since the recorded consent.
    if (a.firebase_expired_session_id && !a.session_id) {
      const s = await this.stripe.checkout.sessions.retrieve(
        a.firebase_expired_session_id,
      );
      check(s.id === a.firebase_expired_session_id && s.status === "expired");
      this.validate(a, s);
    } else if (a.firebase_team_id !== null && !a.firebase_expired_session_id) {
      check(
        a.registered && a.session_id &&
          c.metadata.postpaid_card_session === a.session_id,
      );
      const s = await this.stripe.checkout.sessions.retrieve(a.session_id);
      check(s.id === a.session_id && s.status === "complete");
      this.validate(a, s);
    }
    return c;
  }

  private validate(a: Account, s: Stripe.Checkout.Session) {
    const owner = a.firebase_team_id ?? a.team_id;
    check(
      s.mode === "setup" && s.livemode === this.live &&
        id(s.customer) === a.customer_id &&
        s.client_reference_id === owner &&
        s.metadata?.team_id === owner && s.metadata.card_terms === terms,
    );
  }

  async setup(a: Account) {
    check(a.firebase_team_id === null || a.firebase_expired_session_id);
    const customer = await this.owned(a);
    const url = this.returnUrl(a.team_id);
    const owner = a.firebase_team_id ?? a.team_id;
    const session = await this.stripe.checkout.sessions.create({
      mode: "setup",
      ui_mode: "hosted_page",
      currency: "jpy",
      allowed_payment_method_types: ["card"],
      customer: customer.id,
      client_reference_id: owner,
      success_url: url,
      cancel_url: url,
      metadata: { team_id: owner, card_terms: terms },
    }, { idempotencyKey: "genuineci-card:" + (a.session_id ?? customer.id) });
    this.validate(a, session);
    check(session.status === "open");
    return {
      session: session.id,
      url: redirect(session.url, "checkout.stripe.com"),
    };
  }

  async portal(a: Account) {
    const customer = await this.owned(a);
    const configuration = env("STRIPE_PORTAL_CONFIGURATION_ID");
    const config = await this.stripe.billingPortal.configurations.retrieve(
      configuration,
    );
    const features = config.features;
    check(
      config.id === configuration && config.active &&
        config.livemode === this.live &&
        features.invoice_history.enabled &&
        features.payment_method_update.enabled &&
        !features.subscription_update.enabled && !config.login_page?.enabled &&
        (!features.subscription_cancel.enabled ||
          (features.subscription_cancel.mode === "at_period_end" &&
            features.subscription_cancel.proration_behavior === "none")),
    );
    const return_url = this.returnUrl(a.team_id);
    const result = await this.stripe.billingPortal.sessions.create({
      customer: customer.id,
      configuration,
      return_url,
    });
    check(
      result.livemode === this.live && result.customer === customer.id &&
        id(result.configuration) === configuration &&
        result.return_url === return_url,
    );
    return { url: redirect(result.url, "billing.stripe.com") };
  }

  // Re-read canonical Stripe objects, never trust mutable webhook fields.
  async refresh(a: Account) {
    if (!a.customer_id || !a.session_id) {
      return { state: "unregistered" } as const;
    }
    let customer = await this.owned(a);
    if (!a.registered) {
      const session = await this.stripe.checkout.sessions.retrieve(
        a.session_id,
      );
      check(session.id === a.session_id);
      this.validate(a, session);
      if (session.status === "open") {
        return {
          state: "pending",
          url: redirect(session.url, "checkout.stripe.com"),
        } as const;
      }
      if (session.status === "expired") {
        return { state: "unregistered" } as const;
      }
      const intent = id(session.setup_intent);
      check(session.status === "complete" && intent);
      const setup = await this.stripe.setupIntents.retrieve(intent, {
        expand: ["payment_method"],
      });
      const card = setup.payment_method;
      check(
        setup.id === intent && setup.livemode === this.live &&
          id(setup.customer) === customer.id &&
          setup.status === "succeeded" && setup.usage === "off_session" &&
          card && typeof card !== "string" &&
          card.livemode === this.live && card.type === "card" &&
          id(card.customer) === customer.id,
      );
      // A lost DB commit must not reset a Portal change on a later retry.
      if (customer.metadata.postpaid_card_session !== session.id) {
        customer = await this.stripe.customers.update(customer.id, {
          invoice_settings: { default_payment_method: card.id },
          metadata: { postpaid_card_session: session.id },
        }, { idempotencyKey: "card-default:" + session.id });
        check(
          customer.id === a.customer_id && customer.livemode === this.live &&
            customer.metadata.postpaid_card_session === session.id &&
            id(customer.invoice_settings.default_payment_method) === card.id,
        );
      }
    }
    const method = id(customer.invoice_settings.default_payment_method);
    if (!method) return { state: "needs_card" } as const;
    const card = await this.stripe.paymentMethods.retrieve(method);
    check(card.id === method && card.livemode === this.live);
    return {
      state: card.type === "card" && id(card.customer) === customer.id
        ? "registered"
        : "needs_card",
    } as const;
  }

  async webhook(request: Request) {
    const signature = request.headers.get("stripe-signature");
    if (!signature) return null;
    const secret = env("STRIPE_WEBHOOK_SECRET");
    const event = await this.stripe.webhooks.constructEventAsync(
      await request.text(),
      signature,
      secret,
      300,
      Stripe.createSubtleCryptoProvider(),
    ).catch(() => null);
    if (!event || event.livemode !== this.live) return null;
    switch (event.type) {
      case "checkout.session.completed":
      case "checkout.session.expired":
        return {
          id: event.id,
          customer: id(event.data.object.customer),
          session: event.data.object.id,
        };
      case "payment_method.detached":
        return {
          id: event.id,
          customer: id(event.data.previous_attributes?.customer ?? null),
        };
      case "customer.deleted":
        return { id: event.id, customer: event.data.object.id, removed: true };
      case "customer.updated":
        return { id: event.id, customer: event.data.object.id };
      default:
        return { id: event.id };
    }
  }
}
