import { headers, userId } from "../_shared/auth.ts";
import { database } from "../_shared/database.ts";
import { type Account, Cards, check, terms } from "./cards.ts";
import type { TransactionSql } from "postgres";

type Db = ReturnType<typeof database>;
const id = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;

class Failure extends Error {
  constructor(readonly status: number, reason: string) {
    super(reason);
  }
}

async function member(tx: TransactionSql, team: string, user: string) {
  const [row] =
    await tx`select private.billing_member(${team},${user}) as allowed`;
  if (!row.allowed) throw new Failure(403, "forbidden");
}

async function refresh(tx: TransactionSql, cards: Cards, a: Account) {
  const result = await cards.refresh(a);
  await tx`update private.billing_accounts set
    registered=${["registered", "needs_card"].includes(result.state)},
    verified_at=case when ${result.state === "registered"} then now() end
    where team_id=${a.team_id} and mode=${a.mode}`;
  return result;
}

async function dashboard(request: Request, db: Db, mode: string) {
  const user = await userId(request);
  if (!user) throw new Failure(401, "authentication_required");
  const { teamId: team, action, termsVersion } =
    await request.json().catch(() => null) ?? {};
  if (
    typeof team !== "string" || !id.test(team) ||
    !["setupCard", "status", "portal"].includes(action)
  ) {
    throw new Failure(400, "invalid_request");
  }
  const cloud = mode === "test" || mode === "live";
  if (action === "setupCard") {
    if (termsVersion !== terms) throw new Failure(400, "card_consent_required");
    if (!cloud) throw new Failure(403, "billing_disabled");
    // Persist the idempotency key before making the first Stripe request.
    await db.begin(async (tx) => {
      await member(tx, team, user);
      await tx`insert into private.billing_accounts(team_id,mode) values(${team},${mode})
        on conflict(team_id) do nothing`;
    });
  }
  return await db.begin(async (tx) => {
    await member(tx, team, user);
    const [account] = await tx<Account[]>`select * from private.billing_accounts
      where team_id=${team} for update`;
    check(!account || account.mode === mode);
    if (!cloud) {
      if (action !== "status") throw new Failure(403, "billing_disabled");
      return {
        billingEnabled: false,
        canStartCi: true,
        canManageBilling: false,
        blockReason: "",
      };
    }
    const cards = new Cards(mode);
    if (action === "portal") {
      if (!account?.customer_id) throw new Failure(409, "customer_missing");
      return await cards.portal(account);
    }
    if (action === "setupCard") {
      check(account);
      if (!account.customer_id) {
        account.customer_id = await cards.create(account);
        await tx`update private.billing_accounts set customer_id=${account.customer_id} where team_id=${team}`;
      }
      const current = await refresh(tx, cards, account);
      if (current.state === "pending") return { url: current.url };
      if (current.state === "registered") return { registered: true };
      if (current.state === "needs_card") throw new Failure(409, "use_portal");
      const { session, url } = await cards.setup(account);
      await tx`update private.billing_accounts set session_id=${session}, terms=${terms},
        consent_by=${user}, consent_at=now() where team_id=${team}`;
      return { url };
    }
    const state = account
      ? (await refresh(tx, cards, account)).state
      : "unregistered";
    const [row] =
      await tx`select private.billing_estimate(${team},${user}) as usage`;
    return {
      billingEnabled: true,
      canManageBilling: !!account?.customer_id,
      canStartCi: state === "registered",
      cardSetupStatus: state,
      monthlyUsage: row.usage,
      blockReason: state === "registered"
        ? ""
        : state === "pending"
        ? "payment_pending"
        : "payment_required",
    };
  });
}

async function webhook(request: Request, db: Db, cards: Cards, mode: string) {
  const event = await cards.webhook(request);
  if (!event) throw new Failure(400, "invalid_webhook");
  if (!event.customer) return;
  await db.begin(async (tx) => {
    const inserted =
      await tx`insert into private.billing_events(event_id) values(${event.id})
      on conflict do nothing returning event_id`;
    if (!inserted.count) return;
    const [a] = await tx<Account[]>`select * from private.billing_accounts
      where customer_id=${event.customer!} and mode=${mode} for update`;
    if (!a || (event.session && a.session_id !== event.session)) return;
    if (event.removed) {
      await tx`update private.billing_accounts set verified_at=null, registered=false,
        verify_token=null where team_id=${a.team_id}`;
    } else {
      await refresh(tx, cards, a);
    }
  });
}

async function verify(request: Request, db: Db, cards: Cards, mode: string) {
  const auth = request.headers.get("authorization");
  const token = auth?.startsWith("Bearer ") ? auth.slice(7) : "";
  if (!id.test(token)) throw new Failure(401, "invalid_token");
  await db.begin(async (tx) => {
    const [a] = await tx<
      Account[]
    >`update private.billing_accounts set verify_token=null,
      verify_until=now()+interval '10 seconds'
      where verify_token=${token} and verify_until>now() and mode=${mode} and registered
      returning *`;
    if (!a) throw new Failure(401, "invalid_token");
    await refresh(tx, cards, a);
  });
}

export async function handle(request: Request, db: Db) {
  const path = new URL(request.url).pathname.split("/").pop();
  if (path === "billing" && request.method === "OPTIONS") {
    return new Response(null, { headers });
  }
  if (request.method !== "POST") return new Response(null, { status: 405 });
  try {
    const [{ mode }] = await db`select mode from private.billing_settings`;
    if (path === "billing") {
      return Response.json(await dashboard(request, db, mode), { headers });
    }
    if (mode !== "live" && mode !== "test") {
      throw new Failure(403, "billing_disabled");
    }
    if (path === "webhook") await webhook(request, db, new Cards(mode), mode);
    else if (path === "verify") {
      await verify(request, db, new Cards(mode), mode);
    } else throw new Failure(404, "not_found");
    return new Response(null, { status: 204 });
  } catch (error) {
    const failure = error instanceof Failure
      ? error
      : new Failure(503, "billing_unavailable");
    return Response.json({ error: failure.message }, {
      status: failure.status,
      headers,
    });
  }
}

if (import.meta.main) {
  const db = database(Deno.env.get("BILLING_DB_URL"), "genuineci_billing");
  Deno.serve((req) => handle(req, db));
}
