import { getPrismaClient } from "../services/prisma.js";
// Run once before rollout: all existing starts, including active recordings, remain voice-ended.
const prisma = getPrismaClient();
const result = await prisma.activityEventParticipant.updateMany({ where: { startedAt: { not: null }, voiceEndedAt: null }, data: { voiceEndedAt: new Date() } });
console.info("voice_participation_initialized", { count: result.count });
await prisma.$disconnect();
