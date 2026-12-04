import type { AssetKind } from "./types";

/**
 * Reduce Storage bytes before the CRM gateway validates and strips metadata.
 * Never overwrite the source: if a browser cannot encode WebP, or the result
 * is not materially smaller, the unchanged file is uploaded.
 *
 * Design artwork, testing screenshots and PNG comment attachments retain
 * their exact pixel data; animation is never flattened.
 */
export type ImagePurpose = AssetKind | "comment";
const MIN_BYTES = 160 * 1024;
const MIN_SAVINGS = 0.12;

export async function optimizeImageForStorage(
  file: File,
  purpose: ImagePurpose,
  signal?: AbortSignal,
): Promise<File> {
  const assertActive = () => {
    if (signal?.aborted) throw new Error("Загрузка отменена");
  };
  assertActive();

  if (
    file.size < MIN_BYTES ||
    file.type === "image/gif" ||
    !["image/png", "image/jpeg", "image/webp"].includes(file.type) ||
    purpose === "design" || purpose === "test_screenshot" ||
    (purpose === "comment" && file.type !== "image/jpeg") ||
    typeof document === "undefined" ||
    typeof createImageBitmap !== "function"
  ) return file;

  let bitmap: ImageBitmap | null = null;
  try {
    bitmap = await createImageBitmap(file);
    assertActive();
    if (!bitmap.width || !bitmap.height || bitmap.width * bitmap.height > 32_000_000) {
      return file;
    }

    const maxSide = purpose === "ai" ? 2560 : 2048;
    const ratio = Math.min(1, maxSide / Math.max(bitmap.width, bitmap.height));
    const width = Math.max(1, Math.round(bitmap.width * ratio));
    const height = Math.max(1, Math.round(bitmap.height * ratio));
    const canvas = document.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const context = canvas.getContext("2d");
    if (!context) return file;
    context.imageSmoothingEnabled = true;
    context.imageSmoothingQuality = "high";
    context.drawImage(bitmap, 0, 0, width, height);
    const quality = purpose === "ai" ? 0.9 : purpose === "comment" ? 0.92 : 0.86;
    const encoded = await new Promise<Blob | null>(resolve =>
      canvas.toBlob(resolve, "image/webp", quality));
    assertActive();

    if (!encoded || encoded.type !== "image/webp" ||
        encoded.size >= file.size * (1 - MIN_SAVINGS)) {
      return file;
    }
    const originalBase = file.name.replace(/\.[^.]*$/, "") || "image";
    return new File([encoded], originalBase + ".webp", {
      type: "image/webp", lastModified: file.lastModified,
    });
  } catch {
    assertActive();
    // Fail open to the unchanged image; the server still validates the bytes.
    return file;
  } finally {
    bitmap?.close();
  }
}
