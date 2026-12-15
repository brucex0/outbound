import type { Prisma } from "@prisma/client";
import { z } from "zod";

export const dogID = z.string().uuid().transform(id => id.toLowerCase());
export const dogName = z.string()
  .regex(/^[^\p{Cc}\p{Zl}\p{Zp}\p{Bidi_Control}]*$/u)
  .trim()
  .refine(name => name.length > 0 && Array.from(name).length <= 40, "A dog name must be 1 to 40 characters.");

export const activityDogs = z.array(z.object({ id: dogID, name: dogName }))
  .max(20)
  .refine(dogs => new Set(dogs.map(dog => dog.id)).size === dogs.length, "A dog can appear only once per outing.");

export const activityDogSelect = {
  select: { dogId: true, nameAtTime: true },
  orderBy: { dogId: "asc" },
} as const;

export function activityDogSnapshots(
  companionType: string | null,
  links: { dogId: string; nameAtTime: string }[],
) {
  return companionType === "dog" ? links.map(link => ({ id: link.dogId, name: link.nameAtTime })) : [];
}

export class ActivityDogOwnershipError extends Error {}

export async function saveActivityDogs(
  transaction: Prisma.TransactionClient,
  ownerId: string,
  activityId: string,
  dogs: z.infer<typeof activityDogs> | undefined,
) {
  if (dogs === undefined) return;
  const links = await transaction.activityDog.findMany({ where: { activityId }, select: { dogId: true } });
  const current = new Set(links.map(link => link.dogId));
  const desired = new Set(dogs.map(dog => dog.id));
  const added = dogs.filter(dog => !current.has(dog.id));
  const removed = links.filter(link => !desired.has(link.dogId));
  if (added.length) {
    // An outing recorded offline may upload after its dog was archived on another device.
    const ownedCount = await transaction.dog.count({ where: { ownerId, id: { in: added.map(dog => dog.id) } } });
    if (ownedCount !== added.length) throw new ActivityDogOwnershipError();
  }
  if (removed.length) {
    await transaction.activityDog.deleteMany({ where: { activityId, dogId: { in: removed.map(link => link.dogId) } } });
  }
  if (added.length) {
    await transaction.activityDog.createMany({ data: added.map(dog => ({ activityId, dogId: dog.id, nameAtTime: dog.name })) });
  }
}
