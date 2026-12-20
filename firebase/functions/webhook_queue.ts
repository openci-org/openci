import {
  createWebhookTask,
  getWebhookTaskByDeliveryId,
  requestWebhookTaskPlanning,
} from "@openci/webhooks-admin";
import type { DataConnect } from "firebase-admin/data-connect";
import { randomUUID } from "node:crypto";

const webhookEvents = ["push", "pull_request", "release"] as const;

export interface WebhookDelivery {
  deliveryId: string;
  eventType: (typeof webhookEvents)[number];
  payload: string;
}

export class ConflictingWebhookDeliveryError extends Error {
  constructor() {
    super("Delivery ID is already associated with another event or payload");
  }
}

export async function enqueueWebhook(
  dataConnect: DataConnect,
  delivery: WebhookDelivery,
): Promise<"created" | "duplicate"> {
  const { deliveryId, eventType, payload } = delivery;
  const receivedAt = Math.floor(Date.now() / 1000);
  if (!deliveryId || !webhookEvents.includes(eventType) || !payload || receivedAt < 0) {
    throw new Error("Invalid webhook task");
  }

  let id: string = randomUUID();
  let result: "created" | "duplicate" = "created";
  try {
    await createWebhookTask(dataConnect, {
      id,
      deliveryId,
      eventType,
      payload,
      receivedAt: receivedAt.toString(),
    });
  } catch (error) {
    // A constraint error or lost response is only a successful duplicate if
    // this exact delivery was durably saved. Never classify every DB error as
    // a duplicate, and never upsert an existing task back to pending.
    const existing = (
      await getWebhookTaskByDeliveryId(dataConnect, {
        deliveryId,
      })
    ).data.webhookTask;
    if (!existing) {
      throw error;
    }
    if (existing.eventType !== eventType || existing.payload !== payload) {
      throw new ConflictingWebhookDeliveryError();
    }
    id = existing.id;
    result = "duplicate";
  }
  // Await the small ID-only mutation before acknowledging GitHub. If dispatch
  // fails after storage, redelivery looks up the same task and signals it again.
  await requestWebhookTaskPlanning(dataConnect, { id });
  return result;
}
