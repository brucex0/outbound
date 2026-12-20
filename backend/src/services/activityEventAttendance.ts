import { Prisma, type ActivityEvent, type ActivityEventParticipant } from "@prisma/client";

type DB = Prisma.TransactionClient;
type AttendanceMode = "virtual" | "in_person";
type AttendanceEvent = Pick<ActivityEvent, "status" | "closedAt" | "startsAt" | "endsAt">;
type AttendanceParticipant = Pick<ActivityEventParticipant, "id" | "status" | "attendanceMode" | "arrivedAt" | "finishedAt">;

export const attendingStatuses = ["going", "participating"];

export function rsvpIsOpen(event: AttendanceEvent, now: Date) {
  return !event.closedAt && ["scheduled", "active"].includes(event.status) && now < event.endsAt;
}

export function attendanceWindowIsOpen(event: AttendanceEvent, now: Date) {
  return rsvpIsOpen(event, now) && now.getTime() >= event.startsAt.getTime() - 30 * 60_000;
}

// RSVP intent must never rewrite a recording's start, result, or recorded activity.
export function saveEventAttendance(
  db: DB,
  where: Prisma.ActivityEventParticipantWhereUniqueInput,
  identity: Pick<Prisma.ActivityEventParticipantUncheckedCreateInput, "activityEventId" | "userId" | "guestBrowserDigest" | "guestIndex" | "weeklyGuestId">,
  attendanceMode: AttendanceMode,
  guestRunner?: Prisma.InputJsonValue,
) {
  const details = { status: "going", attendanceMode, ...(guestRunner === undefined ? {} : { guestRunner }) };
  return db.activityEventParticipant.upsert({
    where,
    create: { ...identity, ...details },
    update: { ...details, ...(attendanceMode === "virtual" ? { arrivedAt: null, finishedAt: null } : {}) },
  });
}

export function withdrawEventAttendance(db: DB, where: Prisma.ActivityEventParticipantWhereInput, options: { guest?: boolean; voiceEndedAt?: Date } = {}) {
  return db.activityEventParticipant.updateMany({
    where,
    data: {
      status: "left", arrivedAt: null, finishedAt: null,
      ...(options.guest ? { guestRunner: Prisma.DbNull } : {}),
      ...(options.voiceEndedAt ? { voiceEndedAt: options.voiceEndedAt } : {}),
    },
  });
}

type AttendanceChange = { arrived: boolean } | { finished: boolean };

export async function changeEventAttendance(
  db: DB,
  event: AttendanceEvent,
  participant: AttendanceParticipant | null,
  change: AttendanceChange,
  now: Date,
  rejectDuplicates = false,
) {
  if (!attendanceWindowIsOpen(event, now) || participant?.status !== "going" || participant.attendanceMode !== "in_person") {
    return "unavailable";
  }
  let data: Prisma.ActivityEventParticipantUpdateManyMutationInput;
  if ("arrived" in change) {
    if (participant.finishedAt && !change.arrived) return "undo_finish_first";
    if (Boolean(participant.arrivedAt) === change.arrived) return rejectDuplicates ? "duplicate" : "unchanged";
    data = { arrivedAt: change.arrived ? now : null };
  } else {
    if (!participant.arrivedAt) return "arrival_required";
    if (Boolean(participant.finishedAt) === change.finished) return rejectDuplicates ? "duplicate" : "unchanged";
    data = { finishedAt: change.finished ? now : null };
  }
  // Declining an invitation or losing Group membership can also change the RSVP.
  const changed = await db.activityEventParticipant.updateMany({
    where: {
      id: participant.id, status: "going", attendanceMode: "in_person",
      arrivedAt: participant.arrivedAt, finishedAt: participant.finishedAt,
    },
    data,
  });
  return changed.count ? "updated" : "unavailable";
}
