import crypto from 'node:crypto';
import fs from 'node:fs';
import { config } from '../config.js';
import { prisma } from '../db.js';
import { publish } from '../realtime/hub.js';

/**
 * Push notifications through Firebase Cloud Messaging (HTTP v1), with no SDK: we sign a
 * short-lived Google OAuth token with the project's service-account key and post messages.
 * Everything here is fire-and-forget — a failed notification never breaks an order.
 *
 * Apps register their device token after sign-in (POST /api/push/register).
 */

export type PushApp = 'customer' | 'owner' | 'kitchen' | 'driver';
export interface PushMessage {
  title: string;
  body: string;
  data?: Record<string, string>;
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

let account: ServiceAccount | null | undefined;
function serviceAccount(): ServiceAccount | null {
  if (account !== undefined) return account;
  try {
    const raw = config.firebase.serviceAccountJson || (config.firebase.serviceAccountFile ? fs.readFileSync(config.firebase.serviceAccountFile, 'utf8') : '');
    account = raw ? (JSON.parse(raw) as ServiceAccount) : null;
  } catch (err) {
    console.error('[push] could not read the Firebase service account — push is off', err);
    account = null;
  }
  return account;
}

export const pushEnabled = () => serviceAccount() !== null;

let cached: { token: string; expires: number } | null = null;
async function accessToken(sa: ServiceAccount) {
  if (cached && cached.expires > Date.now() + 60_000) return cached.token;
  const now = Math.floor(Date.now() / 1000);
  const enc = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const unsigned = `${enc({ alg: 'RS256', typ: 'JWT' })}.${enc({
    iss: sa.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  })}`;
  const signature = crypto.createSign('RSA-SHA256').update(unsigned).sign(sa.private_key, 'base64url');
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${unsigned}.${signature}` }).toString(),
  });
  const json = (await res.json()) as { access_token?: string; expires_in?: number; error?: string; error_description?: string };
  if (!json.access_token) throw new Error(`Google sign-in for push failed: ${json.error_description ?? json.error ?? res.status}`);
  cached = { token: json.access_token, expires: Date.now() + (json.expires_in ?? 3600) * 1000 };
  return cached.token;
}

interface FcmError {
  error?: { status?: string; message?: string; details?: { errorCode?: string }[] };
}

async function sendTo(tokens: string[], msg: PushMessage) {
  const sa = serviceAccount();
  if (!sa || !tokens.length) return;
  const bearer = await accessToken(sa);
  await Promise.all(
    tokens.map(async (token) => {
      const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${bearer}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          message: {
            token,
            notification: { title: msg.title, body: msg.body },
            data: msg.data ?? {},
            // "orders" is created by each app (high importance: sound + pop-up).
            android: { priority: 'HIGH', notification: { channel_id: 'orders', sound: 'default' } },
          },
        }),
      });
      if (res.ok) return;
      const err = ((await res.json().catch(() => ({}))) as FcmError).error;
      const code = err?.details?.find((d) => d.errorCode)?.errorCode ?? err?.status;
      // The app was uninstalled or the token rotated: forget this device.
      if (res.status === 404 || code === 'UNREGISTERED' || (res.status === 400 && /registration token/i.test(err?.message ?? ''))) {
        await prisma.pushToken.deleteMany({ where: { token } });
      } else {
        console.warn('[push] send failed', res.status, code, err?.message);
      }
    }),
  );
}

function fire(task: () => Promise<void>) {
  if (!pushEnabled()) return;
  void task().catch((err) => console.error('[push]', err));
}

/** One user's devices for one app (e.g. a driver's phone). */
export function pushToUser(userId: string | null | undefined, app: PushApp, msg: PushMessage) {
  if (!userId) return;
  fire(async () => {
    const rows = await prisma.pushToken.findMany({ where: { userId, app }, select: { token: true } });
    await sendTo(rows.map((r) => r.token), msg);
  });
}

/** Kitchen tablets of a store (plus owners signed in to the kitchen app). */
export function pushToKitchen(storeId: string, msg: PushMessage) {
  fire(async () => {
    const rows = await prisma.pushToken.findMany({
      where: { app: 'kitchen', user: { isActive: true, OR: [{ role: 'owner' }, { role: 'kitchen', storeId }] } },
      select: { token: true },
    });
    await sendTo(rows.map((r) => r.token), msg);
  });
}

/** Everyone signed in to the owner app. */
export function pushToOwners(msg: PushMessage) {
  fire(async () => {
    const rows = await prisma.pushToken.findMany({ where: { app: 'owner', user: { role: 'owner' } }, select: { token: true } });
    await sendTo(rows.map((r) => r.token), msg);
  });
}

/** Store alert: live on the owner's open dashboard, and a push to the owner's phone. */
export function alertStore(storeId: string, orderId: string | null, message: string) {
  publish(`store:${storeId}`, 'alert', { orderId, message });
  pushToOwners({ title: 'Heads up', body: message, ...(orderId ? { data: { orderId } } : {}) });
}
