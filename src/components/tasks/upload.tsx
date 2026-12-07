import { useCallback, useEffect, useId, useRef, useState, type DragEvent, type ReactNode } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { ChevronRight, Download, FileIcon, Maximize2, RefreshCw, UploadCloud, X } from "lucide-react";
import { Progress } from "@/components/ui/progress";
import { cn } from "@/lib/utils";
import { uploadAsset, type UploadStage } from "@/lib/upload";
import { cancelAssetUpload, qk } from "@/lib/api";
import { Button } from "@/components/ui/button";
import { RequiredMark } from "@/components/ui/required-mark";
import type { AssetKind } from "@/lib/types";
import { selectPhotoUploadBatch } from "@/lib/upload-limits";

// Only one gallery receives Ctrl+V at a time, even when a task has multiple photo groups.
const pasteGalleries: string[] = [];
let activePasteGalleryId: string | null = null;

/** React portals bubble through the component tree, not the physical DOM.
 * A gallery gesture must originate on its own non-interactive surface. */
function isFreeGallerySpace(target: EventTarget | null, zone: HTMLElement): boolean {
  if (!(target instanceof Element) || !zone.contains(target)) return false;
  const interactive = target.closest("article, button, a, input, label, summary, details, [role='button'], [role='menuitem']");
  return !interactive || !zone.contains(interactive);
}

export function FileDropzone({
  onFiles,
  disabled,
  accept = "image/jpeg,image/png,image/webp,image/gif",
  hint,
  compact,
  iconOnly = false,
  galleryTitle,
  galleryAction,
  galleryBadge,
  galleryToolbar,
  galleryPanel,
  galleryCount = 0,
  galleryRequired = false,
  galleryPastePriority = false,
  galleryCollapsible = true,
  galleryCollapsed,
  onGalleryCollapsedChange,
  hideTrigger = false,
  children,
}: {
  onFiles: (files: File[]) => void;
  disabled?: boolean;
  accept?: string;
  hint?: string;
  compact?: boolean;
  /** Small replacement control inside an existing photo card. */
  iconOnly?: boolean;
  /** Galleries show a dashed upload area, with photos inside it. */
  galleryTitle?: string;
  /** Optional right-aligned action next to the gallery title. Never nested inside the toggle button. */
  galleryAction?: ReactNode;
  /** Status beside the gallery's photo count. */
  galleryBadge?: ReactNode;
  /** Source switch restricted to the stylist gallery. */
  galleryToolbar?: ReactNode;
  /** Replaces the dropzone content when browsing the private photo library. */
  galleryPanel?: ReactNode;
  galleryCount?: number;
  galleryRequired?: boolean;
  /** Keep the new-task gallery focused for Ctrl+V without requiring images. */
  galleryPastePriority?: boolean;
  galleryCollapsible?: boolean;
  /** Optional controlled accordion state (other galleries manage it locally). */
  galleryCollapsed?: boolean;
  onGalleryCollapsedChange?: (collapsed: boolean) => void;
  /** Read-only galleries allow previews but no selection, drop or paste. */
  hideTrigger?: boolean;
  children?: ReactNode;
}) {
  const [over, setOver] = useState(false);
  const input = useRef<HTMLInputElement>(null);
  // The version dropdown is portalled outside this zone. When it closes,
  // a mouse click can be retargeted to empty gallery space and open the
  // "add file" picker. Only accept pointer clicks that STARTED here.
  const pointerStartedInsideGallery = useRef(false);
  const onFilesRef = useRef(onFiles);
  onFilesRef.current = onFiles;
  const galleryId = useId();
  const galleryContentId = useId();
  const gallery = galleryTitle !== undefined;
  const [localCollapsed, setLocalCollapsed] = useState(false);
  const collapsed = galleryCollapsible && (galleryCollapsed ?? localCollapsed);
  const noUpload = !!disabled || (gallery && (hideTrigger || collapsed));
  useEffect(() => {
    if (!gallery) return;
    // Capture every new gesture before it reaches a gallery/portalled menu.
    // The version trigger can suppress its own click, so resetting only in
    // onClick is insufficient when the next pointerdown occurs in the portal.
    const resetOrigin = () => { pointerStartedInsideGallery.current = false; };
    document.addEventListener("pointerdown",resetOrigin,true);
    return () => document.removeEventListener("pointerdown",resetOrigin,true);
  },[gallery]);
  const toggleGallery = () => {
    if (!galleryCollapsible) return;
    const next = !collapsed;
    if (onGalleryCollapsedChange) onGalleryCollapsedChange(next);
    else setLocalCollapsed(next);
  };

  useEffect(() => {
    if (!gallery || noUpload) return;
    pasteGalleries.push(galleryId);
    // The create dialog has priority while open; otherwise use the first gallery
    // until the user selects a different dashed area.
    if (!activePasteGalleryId || galleryRequired || galleryPastePriority) activePasteGalleryId = galleryId;
    const onPaste = (event: ClipboardEvent) => {
      if (activePasteGalleryId !== galleryId) return;
      const items = Array.from(event.clipboardData?.items ?? []);
      const clipboardFiles = items.length
        ? items.filter(item => item.kind === "file" && item.type.startsWith("image/"))
            .map(item => item.getAsFile()).filter((file): file is File => file !== null)
        : Array.from(event.clipboardData?.files ?? []).filter(file => file.type.startsWith("image/"));
      if (!clipboardFiles.length) return;
      event.preventDefault();
      const files = clipboardFiles.map((file, index) => new File([file],
        file.name && !file.name.startsWith("image.") ? file.name : `clipboard-${Date.now()}-${index + 1}.${file.type.split("/")[1] || "png"}`,
        { type: file.type, lastModified: Date.now() }));
      onFilesRef.current(files);
    };
    window.addEventListener("paste", onPaste);
    return () => {
      window.removeEventListener("paste", onPaste);
      const index = pasteGalleries.indexOf(galleryId);
      if (index !== -1) pasteGalleries.splice(index, 1);
      if (activePasteGalleryId === galleryId) activePasteGalleryId = pasteGalleries[0] ?? null;
    };
  }, [gallery, noUpload, galleryId, galleryRequired, galleryPastePriority]);

  const onDrop = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    // A nested replacement control must not also upload into its parent gallery.
    e.stopPropagation();
    setOver(false);
    if (noUpload) return;
    const files = Array.from(e.dataTransfer.files ?? []);
    if (files.length) onFiles(files);
  };

  const activate = () => {
    if (gallery && !noUpload) activePasteGalleryId = galleryId;
  };

  const pickFile = () => {
    if (!noUpload) {
      activate();
      input.current?.click();
    }
  };

  return (
    <div
      onDragOver={(e) => {
        e.preventDefault();
        e.stopPropagation();
        if (!noUpload) setOver(true);
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node)) setOver(false);
      }}
      onDrop={onDrop}
      className={cn(
        "text-sm text-muted-foreground transition-colors",
        gallery ? "w-full rounded-xl border bg-card p-3 sm:p-4" : "rounded-lg border border-dashed",
        gallery ? "" : iconOnly ? "inline-flex w-auto shrink-0" : "w-full",
        !gallery && (over && !noUpload ? "border-primary bg-accent/40" : "hover:border-primary/60 bg-muted/20"),
        disabled && !hideTrigger && "opacity-60",
      )}
    >
      {gallery ? (
        <>
          <div className="flex flex-wrap items-center gap-2">
           <div className="flex min-w-0 flex-1 flex-wrap items-center gap-2 py-1">
            {galleryCollapsible ? (
             <button
              type="button"
              aria-expanded={!collapsed}
              aria-controls={galleryContentId}
              aria-label={`${collapsed?"Развернуть":"Свернуть"} ${galleryTitle}`}
              title={collapsed?"Развернуть фотографии":"Свернуть фотографии"}
              onClick={toggleGallery}
              className="group inline-flex min-w-0 items-center gap-2 rounded-md text-foreground transition-colors hover:text-primary focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
             >
              <ChevronRight className={cn("size-4 shrink-0 transition-transform",!collapsed&&"rotate-90")} aria-hidden="true"/>
              <span className="min-w-0 truncate text-sm font-medium">{galleryTitle}{galleryRequired&&<RequiredMark/>}</span>
             </button>
            ) : (
             <span className="min-w-0 truncate text-sm font-medium text-foreground">
              {galleryTitle}{galleryRequired&&<RequiredMark/>}
             </span>
            )}
            <span className="inline-flex h-6 min-w-6 shrink-0 items-center justify-center rounded-md bg-muted px-1.5 text-xs font-medium text-muted-foreground" aria-label={"Фотографий: "+galleryCount}>{galleryCount}</span>
            {galleryBadge}
            {galleryToolbar}
           </div>
           {galleryAction&&<div className="ml-auto min-w-0 max-w-full" onClick={event=>event.stopPropagation()}>{galleryAction}</div>}
          </div>
          <div
            id={galleryContentId}
            hidden={collapsed}
            role="group"
            aria-label={"Зона фотографий: " + galleryTitle}
            tabIndex={noUpload ? undefined : 0}
            title={noUpload ? undefined : "Нажмите, перетащите изображения или используйте Ctrl+V"}
            onPointerDownCapture={e => {
              pointerStartedInsideGallery.current = isFreeGallerySpace(e.target, e.currentTarget);
              if (e.target instanceof Node && e.currentTarget.contains(e.target)) activate();
            }}
            onPointerCancelCapture={() => { pointerStartedInsideGallery.current = false; }}
            onFocusCapture={e => {
              if (e.target instanceof Node && e.currentTarget.contains(e.target)) activate();
            }}
            onClick={e => {
              const pointerStartedHere = pointerStartedInsideGallery.current;
              pointerStartedInsideGallery.current = false;
              if (noUpload) return;
              // A menu-item click must not open the gallery's file picker if
              // its portal unmounted before the browser dispatched click.
              // detail=0 also allows keyboard/assistive-technology activation.
              if (e.detail > 0 && !pointerStartedHere) return;
              // Ignore portalled menus and nested interactive elements.
              // Outer <details> containing the gallery does not block free space.
              if (!isFreeGallerySpace(e.target, e.currentTarget)) return;
              pickFile();
            }}
            onKeyDown={e => {
              if (e.target !== e.currentTarget || noUpload) return;
              if (e.key === "Enter" || e.key === " ") {
                e.preventDefault();
                pickFile();
              }
            }}
            className={cn(
              "mt-3 min-h-28 rounded-lg border border-dashed p-3 transition-colors",
              noUpload ? "border-border/70 bg-muted/10" : "cursor-pointer border-border hover:border-primary/60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring",
              over && !noUpload ? "border-primary bg-accent/40" : "bg-muted/10",
            )}
          >
            {galleryPanel
             ? <div className="space-y-4">
                {galleryPanel}
                {galleryCount>0 && children}
               </div>
             :galleryCount > 0 ? children : (
              <div className="flex min-h-20 flex-col items-center justify-center gap-1 text-center text-xs text-muted-foreground">
                {!noUpload && <UploadCloud className="size-5" aria-hidden="true" />}
                <span>{noUpload ? "Фотографии пока не добавлены" : "Нажмите или перетащите фотографии сюда"}</span>
                {!noUpload && <span className="opacity-80">Можно вставить изображение через Ctrl+V</span>}
              </div>
            )}
          </div>
        </>
      ) : (
        <button
          type="button"
          disabled={disabled}
          onClick={() => input.current?.click()}
          aria-label={iconOnly ? (hint || "Заменить фотографию") : undefined}
          title={iconOnly ? (hint || "Заменить фотографию") : undefined}
          className={cn(
            "flex items-center justify-center rounded-lg text-center hover:bg-muted/50",
            "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-ring",
            iconOnly ? "size-7 p-0" : cn("w-full flex-col gap-1", compact ? "p-3" : "p-6"),
            disabled && "cursor-not-allowed",
          )}
        >
          {iconOnly ? <RefreshCw className="size-3.5" aria-hidden="true" /> : (
            <>
              <UploadCloud className="size-5" aria-hidden="true" />
              <span><b className="font-medium text-foreground">Перетащите файлы</b> или нажмите, чтобы выбрать</span>
              {hint && <span className="text-xs">{hint}</span>}
            </>
          )}
        </button>
      )}
      <input
        ref={input}
        type="file"
        multiple
        accept={accept}
        className="sr-only"
        tabIndex={-1}
        aria-label="Выбрать файлы для загрузки"
        disabled={noUpload}
        onChange={(e) => {
          const files = Array.from(e.target.files ?? []);
          e.target.value = "";
          if (files.length) onFiles(files);
        }}
      />
      {!gallery && children && <div className="border-t border-dashed p-3">{children}</div>}
    </div>
  );
}

/** Auto-fill cells expand across the dashed gallery without stretching one last-row photo. */
export const PHOTO_TILE_GRID_CLASS = "grid grid-cols-[repeat(auto-fill,minmax(min(100%,7.25rem),1fr))] items-start gap-2";
export const PHOTO_DETAIL_GRID_CLASS = "grid grid-cols-[repeat(auto-fill,minmax(min(100%,9.5rem),1fr))] items-start gap-2";

export interface UploadItem {
  id: string;
  kind: AssetKind;
  file: File;
  replacingSlotId?: string;
  savedSlotId?: string;
  /** Exact private Storage path of the uploaded version for local preview handoff. */
  storagePath?: string;
  name: string;
  size: number;
  progress: number;
  stage: UploadStage | "queued" | "error";
  error?: string;
  preview?: string;
}

export function useUploadQueue(taskId: string | null) {
  const [items, setItems] = useState<UploadItem[]>([]);
  const qc = useQueryClient();
  const controllers = useRef(new Map<string, AbortController>());
  const registering = useRef(new Set<string>());
  const cancelled = useRef(new Set<string>());

  // Prevent abandoned uploads/previews when the task dialog is closed.
  const itemsRef = useRef(items);
  itemsRef.current = items;
  useEffect(() => () => {
    for (const [id, controller] of controllers.current) {
      cancelled.current.add(id);
      controller.abort();
    }
    itemsRef.current.forEach(item => {
      if (item.preview) URL.revokeObjectURL(item.preview);
    });
  }, []);

  const patch = (id: string, updates: Partial<UploadItem>) =>
    setItems(previous => previous.map(item =>
      item.id === id ? { ...item, ...updates } : item));

  const cancel = useCallback((id: string) => {
    // Once version registration begins, the database may already have saved it.
    // Do not imply that a committed image can still be cancelled.
    if (registering.current.has(id)) return;
    cancelled.current.add(id);
    controllers.current.get(id)?.abort();
    setItems(previous => previous.filter(item => {
      if (item.id !== id) return true;
      if (item.preview) URL.revokeObjectURL(item.preview);
      return false;
    }));
  }, []);

  const enqueue = useCallback(
    async (kind: AssetKind, files: File[], opts?: { slotId?: string; taskIdOverride?: string }) => {
      const tid = opts?.taskIdOverride ?? taskId;
      if (!tid) return { ok: 0, failed: files.length, cancelled: 0 };
      // Validate every entry even if called directly by another uploader.
      const { accepted } = selectPhotoUploadBatch(files, 0);
      const entries = accepted.map(file => {
        const id = crypto.randomUUID();
        const controller = new AbortController();
        controllers.current.set(id, controller);
        return {
          file, controller,
          item: {
            id, kind, file,
            ...(opts?.slotId ? { replacingSlotId: opts.slotId } : {}),
            name: file.name, size: file.size, progress: 0,
            stage: "queued" as const,
            ...(file.type.startsWith("image/") ? { preview: URL.createObjectURL(file) } : {}),
          },
        };
      });
      setItems(previous => [...entries.map(entry => entry.item), ...previous]);
      let ok = 0, cancelledCount = 0;
      // Sequential upload preserves slot order. Queued items can be cancelled.
      for (const { file, item, controller } of entries) {
        let createdSlotId: string | undefined;
        let path: string | undefined;
        try {
          if (controller.signal.aborted) { cancelledCount++; continue; }
          const savedSlotId = await uploadAsset({
            taskId: tid, kind, file,
            ...(opts?.slotId ? { slotId: opts.slotId } : {}),
            signal: controller.signal,
            onProgress: (progress, stage) => {
              if (stage === "register") registering.current.add(item.id);
              patch(item.id, { progress, stage });
            },
            onSlotCreated: slotId => {
              createdSlotId = slotId;
              patch(item.id, { savedSlotId: slotId });
            },
            onStoragePath: storagePath => {
              path = storagePath;
              patch(item.id, { storagePath });
            },
          });
          // A registration already in progress completes atomically.
          patch(item.id, { savedSlotId, stage: "done", progress: 100 });
          ok++;
        } catch (error) {
          if (controller.signal.aborted || cancelled.current.has(item.id)) {
            cancelledCount++;
            const slotId = createdSlotId ?? opts?.slotId;
            if (slotId && (createdSlotId || path)) {
              try {
                await cancelAssetUpload(tid, slotId, path);
              } catch (cleanupError) {
                console.error("Could not clean up cancelled image upload", cleanupError);
              }
            }
          } else {
            // The storage upload may have succeeded before database registration
            // failed. The RPC refuses to cancel an already registered photo.
            const cleanupSlotId = createdSlotId ?? opts?.slotId;
            if (cleanupSlotId && (createdSlotId || path)) {
              try {
                await cancelAssetUpload(tid, cleanupSlotId, path);
              } catch (cleanupError) {
                console.error("Could not clean up failed image upload", cleanupError);
              }
            }
            patch(item.id, {
              stage: "error",
              error: error instanceof Error ? error.message : "Ошибка",
            });
          }
        } finally {
          controllers.current.delete(item.id);
          registering.current.delete(item.id);
          cancelled.current.delete(item.id);
        }
      }
      void qc.invalidateQueries({ queryKey: qk.task(tid) });
      void qc.invalidateQueries({ queryKey: qk.taskPart(tid, "slots") });
      return {
        ok, cancelled: cancelledCount,
        failed: entries.length - ok - cancelledCount + files.length - entries.length,
      };
    },
    [taskId, qc],
  );

  // Finished previews belong to the now-saved photo until the modal unmounts:
  // revoking them here makes the new card blank while the server URL is fetched.
  // Failed attempts have no saved image and can be safely discarded.
  const clearDone = () => setItems(previous => previous.filter(item => {
    if (item.stage !== "error") return true;
    if (item.preview) URL.revokeObjectURL(item.preview);
    return false;
  }));
  const discardForSlot = (slotId: string) => setItems(previous => previous.filter(item => {
    if (item.savedSlotId !== slotId && item.replacingSlotId !== slotId) return true;
    controllers.current.get(item.id)?.abort();
    if (item.preview) URL.revokeObjectURL(item.preview);
    return false;
  }));
  return { items, enqueue, clearDone, discardForSlot, cancel };
}

const STAGE_LABEL: Record<UploadItem["stage"], string> = {
  queued: "В очереди",
  slot: "Создаём слот…",
  upload: "Загрузка",
  register: "Регистрируем версию…",
  done: "Загружено",
  error: "Ошибка",
};

/** Show upload progress on the photo rather than in a separate list. */
export function UploadProgressOverlay({ item }: { item: UploadItem }) {
  if (item.stage === "done") return null;
  const message = item.stage === "error" ? item.error || "Не удалось загрузить" :
    item.stage === "upload" ? `Загрузка ${item.progress}%` : STAGE_LABEL[item.stage];
  return (
    <div className="pointer-events-none absolute inset-x-0 bottom-0 bg-background/90 px-1.5 py-1.5 backdrop-blur-sm">
      <Progress
        value={item.stage === "error" ? 0 : item.progress}
        aria-label={`Загрузка ${item.name}`}
        className="h-1.5"
      />
      <p className={cn("mt-1 truncate text-[10px]", item.stage === "error" ? "text-tone-danger" : "text-foreground")} title={message}>
        {message}
      </p>
    </div>
  );
}

/** An uploading photo has the SAME dimensions and controls as a saved photo.
 * Only cancellation is interactive until the version becomes available.
 */
export function PendingPhotoCard({ item, onCancel }: {
  item: UploadItem;
  onCancel?: (id: string) => void;
}) {
  const mayCancel = item.stage !== "register" && item.stage !== "done";
  return (
    <article data-upload-stage={item.stage}
      className="min-w-0 overflow-hidden rounded-2xl border border-border/80 bg-card p-2.5 shadow-sm">
      <div className="relative aspect-[3/2] overflow-hidden rounded-xl bg-muted/30">
        {item.preview
          ? <img src={item.preview} alt={item.name} className="h-full w-full object-cover opacity-90"/>
          : <div className="flex h-full items-center justify-center">
              <FileIcon className="size-6 text-muted-foreground" aria-hidden="true"/>
            </div>}
        <button type="button" disabled
          title="Просмотр доступен после загрузки"
          aria-label={`Просмотреть фото ${item.name}`}
          className="absolute right-2 top-2 z-10 flex size-6 items-center justify-center rounded-md border border-media-foreground/15 bg-media-overlay text-media-foreground opacity-50"
        ><Maximize2 className="size-3.5" aria-hidden="true"/></button>
        <UploadProgressOverlay item={item}/>
      </div>
      <div className="mt-2.5 flex min-w-0 items-center gap-1.5">
         <div className="ml-auto flex shrink-0 items-center gap-0.5">
           <Button type="button" size="icon" variant="ghost" className="size-7" disabled
            title="Скачать после загрузки" aria-label={`Скачать фото ${item.name}`}>
            <Download className="size-4" aria-hidden="true"/>
          </Button>
          <Button type="button" size="icon" variant="ghost"
            className="size-7 text-muted-foreground hover:text-destructive"
            title={mayCancel ? "Отменить загрузку" : "Сохраняем фотографию…"}
            aria-label={`Отменить загрузку ${item.name}`}
            disabled={!mayCancel || !onCancel} onClick={() => onCancel?.(item.id)}>
            <X className="size-4" aria-hidden="true"/>
          </Button>
        </div>
      </div>
    </article>
  );
}

