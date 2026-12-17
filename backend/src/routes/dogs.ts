import { zValidator } from "@hono/zod-validator";
import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import { z } from "zod";
import { dogID, dogName } from "../services/activityDogs.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { requireDatabase } from "../services/database.js";
import { decodeDogPhoto, maximumDogPhotoBase64Length } from "../services/dogPhoto.js";
import { getPrismaClient } from "../services/prisma.js";
import type { AppEnv } from "../types/hono.js";

const router = new Hono<AppEnv>();
const dogParameters = z.object({ id: dogID });
const dogProfile = { id: true, name: true, photo: { select: { revision: true } } } as const;
const profileFields = (dog: { id: string; name: string; photo: { revision: string } | null }) => ({
  id: dog.id,
  name: dog.name,
  photoRevision: dog.photo?.revision,
});

router.get("/", async c => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const prisma = getPrismaClient();
  const dogs = await prisma.dog.findMany({
    where: { ownerId: user.id, archivedAt: null },
    orderBy: [{ createdAt: "asc" }, { id: "asc" }],
    select: dogProfile,
  });
  const hasCreatedDog = dogs.length > 0 || !!await prisma.dog.findFirst({
    where: { ownerId: user.id }, select: { id: true },
  });
  return c.json({ dogs: dogs.map(profileFields), hasCreatedDog });
});

router.put("/:id", bodyLimit({
  maxSize: maximumDogPhotoBase64Length + 2048,
  onError: c => {
    console.info("[dogs] profile photo rejected reason=body_too_large status=413");
    return c.json({ error: "Dog photo is too large.", code: "photo_invalid" }, 413);
  },
}),
  zValidator("param", dogParameters),
  zValidator("json", z.object({
    name: dogName.optional(),
    photoBase64: z.string().min(1).max(maximumDogPhotoBase64Length).optional().nullable(),
  }).refine(body => body.name !== undefined || body.photoBase64 !== undefined, "A dog name or photo change is required.")), async c => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const { id } = c.req.valid("param");
  const { name, photoBase64 } = c.req.valid("json");
  const photo = typeof photoBase64 === "string" ? await decodeDogPhoto(photoBase64) : null;
  if (typeof photoBase64 === "string" && !photo) {
    console.info("[dogs] profile photo rejected reason=invalid_image status=400");
    return c.json({ error: "Dog photo must be a JPEG up to 512 × 512 pixels and 256 KB.", code: "photo_invalid" }, 400);
  }
  const dog = await getPrismaClient().$transaction(async transaction => {
    // Client-generated IDs permit retry after an offline save or a lost response.
    if (name !== undefined) {
      await transaction.dog.createMany({ data: [{ id, name, ownerId: user.id }], skipDuplicates: true });
    }
    const activeDog = { id, ownerId: user.id, archivedAt: null };
    // Serialize photo edits with each other and with archiving the same dog.
    const [ownedDog] = await transaction.$queryRaw<{ id: string }[]>`
      SELECT "id" FROM "Dog" WHERE "id" = ${id} AND "ownerId" = ${user.id} AND "archivedAt" IS NULL FOR UPDATE
    `;
    if (!ownedDog) return null;
    if (name !== undefined) {
      await transaction.dog.updateMany({ where: { ...activeDog, name: { not: name } }, data: { name } });
    }
    if (photoBase64 === null) {
      await transaction.dogPhoto.deleteMany({ where: { dogId: id } });
    } else if (photo) {
      await transaction.dogPhoto.upsert({ where: { dogId: id }, create: { dogId: id, ...photo }, update: photo });
    }
    return transaction.dog.findFirst({ where: activeDog, select: dogProfile });
  });
  if (!dog) {
    console.info("[dogs] profile update rejected reason=unavailable status=409");
    return c.json({ error: "Dog profile is unavailable.", code: "dog_unavailable" }, 409);
  }
  return c.json(profileFields(dog));
});

router.get("/:id/photo", zValidator("param", dogParameters), async c => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const photo = await getPrismaClient().dogPhoto.findFirst({
    where: { dogId: c.req.valid("param").id, dog: { ownerId: user.id, archivedAt: null } },
    select: { jpeg: true, revision: true },
  });
  if (!photo) return c.json({ error: "Dog photo is unavailable." }, 404);
  return c.body(new Uint8Array(photo.jpeg), 200, {
    "Content-Type": "image/jpeg",
    "Cache-Control": "private, no-store",
    "ETag": `"${photo.revision}"`,
  });
});

router.delete("/:id", zValidator("param", dogParameters), async c => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const id = c.req.valid("param").id;
  await getPrismaClient().$transaction(async transaction => {
    const archived = await transaction.dog.updateMany({
      where: { id, ownerId: user.id, archivedAt: null },
      data: { archivedAt: new Date() },
    });
    if (archived.count) await transaction.dogPhoto.deleteMany({ where: { dogId: id } });
  });
  return c.body(null, 204);
});

export default router;
