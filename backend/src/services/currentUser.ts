import type { Context } from "hono";
import { Prisma } from "@prisma/client";
import { getPrismaClient } from "./prisma.js";
import type { AppEnv, AuthContext } from "../types/hono.js";
import { isReservedUsername } from "./usernames.js";

import { accountTimeZone } from "./accountCalendar.js";

type RegistrationProfile = { username?: string; displayName?: string };

export function getAuthenticatedIdentity(c: Pick<Context<AppEnv>, "get">): AuthContext | null { return c.get("auth"); }

export async function getAuthenticatedAppUser(c: Pick<Context<AppEnv>, "get" | "req">, profile: RegistrationProfile = {}) {
  const auth = getAuthenticatedIdentity(c);
  const user = auth ? await resolveAuthenticatedAppUser(auth, profile) : null;
  if (user && !user.calendarTimeZone) await accountTimeZone(user.id, c.req.header("X-Plainstride-Time-Zone"));
  return user;
}

export async function resolveAuthenticatedAppUser(auth: AuthContext, profile: RegistrationProfile = {}) {
  const prisma = getPrismaClient();
  if (auth.internalUserId) return prisma.user.findUnique({ where: { id: auth.internalUserId } });
  const normalizedEmail = auth.email?.trim().toLowerCase() || null;
  return prisma.$transaction(async (tx) => {
    const existing = await tx.authIdentity.findUnique({
      where: { provider_providerSubject: { provider: auth.provider, providerSubject: auth.providerSubject } },
      include: { user: true },
    });
    if (existing) {
      await tx.authIdentity.update({ where: { id: existing.id }, data: {
        email: auth.email, normalizedEmail, emailVerified: auth.emailVerified, displayName: auth.name,
      }});
      const recoveredName = auth.name?.trim().slice(0, 50);
      const shouldRecoverName = existing.user.displayName === "Runner" && recoveredName;
      const verifiedEmail = auth.emailVerified ? normalizedEmail : existing.user.normalizedEmail;
      if (shouldRecoverName || verifiedEmail !== existing.user.normalizedEmail) {
        return tx.user.update({ where: { id: existing.user.id }, data: {
          displayName: shouldRecoverName || existing.user.displayName,
          normalizedEmail: verifiedEmail,
        }});
      }
      return existing.user;
    }
    const username = await uniqueUsername(tx, usernameCandidates(profile.username, auth.name, auth.email));
    return tx.user.create({ data: {
      firebaseUid: auth.provider === "firebase" ? auth.providerSubject : null,
      normalizedEmail, username,
      displayName: (profile.displayName ?? auth.name ?? "Runner").trim().slice(0, 50) || "Runner",
      avatarUrl: auth.picture,
      authIdentities: { create: { provider: auth.provider, providerSubject: auth.providerSubject,
        email: auth.email, normalizedEmail, emailVerified: auth.emailVerified, displayName: auth.name } },
    }});
  }, { isolationLevel: Prisma.TransactionIsolationLevel.Serializable });
}

function usernameCandidates(explicit: string | undefined, name: string | null, email: string | null) {
  for (const value of [explicit, name, email?.split("@")[0]]) {
    const sanitized = value?.toLowerCase().replace(/[^a-z0-9_]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 30);
    if (sanitized) return sanitized;
  }
  return "runner";
}

async function uniqueUsername(tx: Prisma.TransactionClient, base: string) {
  if (!isReservedUsername(base)
      && !(await tx.user.findUnique({ where: { username: base } }))
      && !(await tx.usernameReservation.findUnique({ where: { username: base } }))) return base;
  for (let suffix = 2; suffix < 10_000; suffix += 1) {
    const candidate = `${base.slice(0, 30 - String(suffix).length - 1)}-${suffix}`;
    if (!isReservedUsername(candidate)
        && !(await tx.user.findUnique({ where: { username: candidate } }))
        && !(await tx.usernameReservation.findUnique({ where: { username: candidate } }))) return candidate;
  }
  return `runner-${crypto.randomUUID().slice(0, 8)}`;
}
