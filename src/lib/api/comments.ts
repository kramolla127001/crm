import { gateway, uploadLocalCommentImage } from "../local-client";
import { optimizeImageForStorage } from "../image-optimization";
import type { TaskComment, TaskCommentPhoto, TaskStageComment } from "../types";
import { AppError } from "./shared";

export const fetchComments = (taskId: string) => gateway<TaskComment[]>("comments", { task_id: taskId });
export async function addComment(taskId: string, _authorId: string, body: string) {
  await gateway("add_comment", { task_id: taskId, body });
}
/** Stage threads are stored separately from global task comments and event logs. */
export const fetchStageComments = (taskId: string) =>
  gateway<TaskStageComment[]>("stage_comments", { task_id: taskId });

/** Validate and upload photo bytes through CRM authorization, not anonymous Storage. */
export async function uploadCommentPhoto(taskId: string, stageId: string, file: File): Promise<TaskCommentPhoto> {
  if (file.size < 1 || file.size > 15 * 1024 * 1024) throw new AppError("Максимальный размер фотографии 15 МБ");
  if (!["image/jpeg", "image/png", "image/webp", "image/gif"].includes(file.type)) {
    throw new AppError("Допустимы JPG, PNG, WebP и GIF");
  }
  const storedFile = await optimizeImageForStorage(file, "comment");
  return uploadLocalCommentImage(taskId, stageId, storedFile);
}

export async function addStageComment(
  taskId: string, stageId: string, body: string, photos?: TaskCommentPhoto[],
) {
  return gateway<TaskStageComment>("add_stage_comment", {
    task_id: taskId, stage_id: stageId, body,
    ...(photos !== undefined ? { photos } : {}),
  });
}

/** Best-effort cleanup of our own still-unattached stage-comment images. */
export async function cleanupCommentPhotos(paths: string[]): Promise<void> {
  if (paths.length) await gateway("comment_photo_cleanup", {paths});
}
