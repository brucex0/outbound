import { z } from "zod";

export const weightGrams = z.number().int().min(1).max(1_000_000);
