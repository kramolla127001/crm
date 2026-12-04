import { gateway } from "../local-client";
import type { ReviewRejection } from "../types";

export const fetchRejectionsBetween = (from: string, to: string) =>
  gateway<ReviewRejection[]>("rejections_between", { from, to });
