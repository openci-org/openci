import assert from "node:assert/strict";
import Stripe from "stripe";
import { StripeBilling } from "../../../lib/functions/billing/stripe.js";

export const now = Math.floor(Date.now() / 1000);
export const config = {
  enabled: true,
  livemode: false,
  origin: "https://dashboard.test",
  portalId: "bpc_test",
};
export function intent(teamId = "team") {
  return {
    teamId,
    idempotencyKey: "purchase-key",
    livemode: false,
    createdAt: String(now - 10),
    planId: "light",
    stripeCustomerId: "cus_test",
    stripePriceId: "price_light",
    successUrl: "https://dashboard.test/billing?teamId=" + teamId + "&result=success",
    cancelUrl: "https://dashboard.test/billing?teamId=" + teamId + "&result=cancel",
  };
}
export function session(i = intent()) {
  return {
    id: "cs_test",
    object: "checkout.session",
    mode: "subscription",
    ui_mode: "hosted_page",
    customer: i.stripeCustomerId,
    livemode: false,
    client_reference_id: i.teamId,
    metadata: { team_id: i.teamId, checkout_creation_key: i.idempotencyKey },
    success_url: i.successUrl,
    cancel_url: i.cancelUrl,
    status: "open",
    payment_status: "unpaid",
    subscription: null,
    expires_at: now + 3600,
    url: "https://checkout.stripe.com/c/pay/cs_test",
    line_items: {
      data: [{ quantity: 1, price: { id: i.stripePriceId } }],
      has_more: false,
    },
  };
}
export function stripeFixture(route, overrides = {}) {
  const requests = [];
  const client = new Stripe("sk_test_fake", {
    maxNetworkRetries: 0,
    telemetry: false,
    httpClient: Stripe.createFetchHttpClient(async (url, init) => {
      const request = {
        url: new URL(url),
        method: init.method,
        body: new URLSearchParams(init.body),
        headers: new Headers(init.headers),
      };
      requests.push(request);
      const body = await route(request);
      assert.ok(body, `Unexpected Stripe request: ${request.method} ${request.url.pathname}`);
      return new Response(JSON.stringify(body), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }),
  });
  return { client, requests, stripe: new StripeBilling(client, { ...config, ...overrides }) };
}
