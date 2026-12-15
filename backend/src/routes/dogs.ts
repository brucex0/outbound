import { zValidator } from "@hono/zod-validator";
import { Hono } from "hono";
import { z } from "zod";
import { dogID, dogName } from "../services/activityDogs.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { requireDatabase } from "../services/database.js";
import { getPrismaClient } from "../services/prisma.js";
import type { AppEnv } from "../types/hono.js";

const router = new Hono<AppEnv>();
const dogParameters = z.object({ id: dogID });
const dogProfile = { id: true, name: true } as const;

router.get("/", async c => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const dogs = await getPrismaClient().dog.findMany({
    where: { ownerId: user.id, archivedAt: null },
    orderBy: [{ createdAt: "asc" }, { id: "asc" }],
    select: dogProfile,
  });
  return c.json({ dogs });
});

router.put("/:id", zValidator("param", dogParameters), zValidator("json", z.object({ name: dogName })), async c => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const { id } = c.req.valid("param");
  const { name } = c.req.valid("json");
  const dog = await getPrismaClient().$transaction(async transaction => {
    // Client-generated IDs permit retry after an offline save or a lost response.
    await transaction.dog.createMany({ data: [{ id, name, ownerId: user.id }], skipDuplicates: true });
    const activeDog = { id, ownerId: user.id, archivedAt: null };
    await transaction.dog.updateMany({ where: { ...activeDog, name: { not: name } }, data: { name } });
    return transaction.dog.findFirst({ where: activeDog, select: dogProfile });
  });
  if (!dog) {
    console.info("[dogs] profile update rejected reason=unavailable status=409");
    return c.json({ error: "Dog profile is unavailable.", code: "dog_unavailable" }, 409);
  }
  return c.json(dog);
});

router.delete("/:id", zValidator("param", dogParameters), async c => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  await getPrismaClient().dog.updateMany({
    where: { id: c.req.valid("param").id, ownerId: user.id, archivedAt: null },
    data: { archivedAt: new Date() },
  });
  return c.body(null, 204);
});

export default router;
