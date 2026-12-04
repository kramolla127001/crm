import { useEffect, useRef, useState, type CSSProperties, type KeyboardEvent } from "react";
import { ChevronLeft, ChevronRight } from "lucide-react";
import { Button } from "@/components/ui/button";
import { signedUrl } from "@/lib/api";
import { Dialog, DialogContent, DialogTitle } from "@/components/ui/dialog";

type Size = { width: number; height: number };

/** Shared, non-destructive image viewer for new uploads and saved task assets. */
export function ImageLightbox({
  url, name = "Фотография", sourcePath, onClose,
  position = 0, total = 1, onPrevious, onNext,
  busy = false,
}: {
  url: string | null;
  name?: string;
  /** Private storage key, used only to recover a failed image download. */
  sourcePath?: string | undefined;
  onClose: () => void;
  /** Zero-based position in the current material group (never across galleries). */
  position?: number;
  total?: number;
  onPrevious?: (() => void) | undefined;
  onNext?: (() => void) | undefined;
  busy?: boolean;
}) {
  const [rotation, setRotation] = useState(0);
  const [natural, setNatural] = useState<Size | null>(null);
  const [stage, setStage] = useState<Size>({ width: 0, height: 0 });
  const stageRef = useRef<HTMLDivElement>(null);
  const touchStart = useRef<{ x: number; y: number } | null>(null);
  const [recovered, setRecovered] = useState<{ initial: string; path: string; url: string } | null>(null);
  const retriesRef = useRef(0);
  const retryTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const generationRef = useRef(0);
  const displayedUrl = recovered?.initial === url && recovered.path === sourcePath ? recovered.url : url;

  useEffect(() => {
    generationRef.current += 1;
    retriesRef.current = 0;
    setRecovered(null);
    if (retryTimerRef.current) clearTimeout(retryTimerRef.current);
    retryTimerRef.current = null;
    return () => {
      generationRef.current += 1;
      if (retryTimerRef.current) clearTimeout(retryTimerRef.current);
      retryTimerRef.current = null;
    };
  }, [url, sourcePath]);

  const onDownloadError = () => {
    if (!url || !sourcePath || retriesRef.current >= 2 || retryTimerRef.current) return;
    const generation = generationRef.current;
    const nextAttempt = (index: number) => {
      if (index > 2 || generation !== generationRef.current) return;
      retriesRef.current = index;
      retryTimerRef.current = setTimeout(() => {
        retryTimerRef.current = null;
        void signedUrl(sourcePath).then(fresh => {
          if (generation === generationRef.current) {
            setRecovered({ initial: url, path: sourcePath, url: fresh });
          }
        }).catch(() => {
          if (generation === generationRef.current) nextAttempt(index + 1);
        });
      }, 500 * index);
    };
    nextAttempt(retriesRef.current + 1);
  };


  useEffect(() => {
    setRotation(0);
    setNatural(null);
  }, [url]);

  useEffect(() => {
    if (!url) return;
    const measure = () => {
      const rect = stageRef.current?.getBoundingClientRect();
      if (rect) setStage({ width: rect.width, height: rect.height });
    };
    measure();
    window.addEventListener("resize", measure);
    return () => window.removeEventListener("resize", measure);
  }, [url]);

  // Fit the rotated bounding box, not just the unrotated image dimensions.
  const sideways = Math.abs(rotation % 180) === 90;
  const scale = natural && stage.width > 0 && stage.height > 0
    ? Math.min(1,
      stage.width / (sideways ? natural.height : natural.width),
      stage.height / (sideways ? natural.width : natural.height))
    : null;
  const imageStyle: CSSProperties = {
    transform: `translate(-50%, -50%) rotate(${rotation}deg)`,
    ...(natural && scale !== null
      ? { width: natural.width * scale, height: natural.height * scale }
      : { maxWidth: "100%", maxHeight: "100%" }),
  };

  const goPrevious = () => { if (!busy && position > 0) onPrevious?.(); };
  const goNext = () => { if (!busy && position + 1 < total) onNext?.(); };
  const onViewerKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.altKey || event.ctrlKey || event.metaKey ||
        ["INPUT", "TEXTAREA", "SELECT"].includes((event.target as HTMLElement).tagName)) return;
    if (event.key === "ArrowLeft" && onPrevious) {
      event.preventDefault();
      goPrevious();
    } else if (event.key === "ArrowRight" && onNext) {
      event.preventDefault();
      goNext();
    }
  };
  const hasNavigation = total > 1 && (!!onPrevious || !!onNext);

  return (
    <Dialog open={!!url} onOpenChange={(open) => { if (!open) onClose(); }}>
      <DialogContent
        hideCloseButton
        aria-describedby={undefined}
        onKeyDown={onViewerKeyDown}
        className="flex h-[min(92dvh,920px)] w-[min(96vw,1280px)] max-w-none flex-col gap-0 overflow-hidden border bg-background p-0 sm:rounded-xl"
      >
        <DialogTitle className="sr-only">Просмотр изображения</DialogTitle>
        <div className="flex shrink-0 items-center justify-between gap-3 border-b px-4 py-2">
          <div className="min-w-0 flex-1">
            <p className="truncate text-sm font-medium" title={name}>{name}</p>
            {hasNavigation && <p className="text-xs text-muted-foreground">Фото {position + 1} из {total}</p>}
          </div>
          <Button type="button" variant="ghost" onClick={onClose} aria-label="Закрыть просмотр">Закрыть</Button>
        </div>
        <div ref={stageRef} className="relative min-h-0 flex-1 overflow-hidden bg-muted/40"
          onTouchStart={event => { const touch = event.touches[0]; if (touch) touchStart.current = { x: touch.clientX, y: touch.clientY }; }}
          onTouchEnd={event => {
            const start = touchStart.current;
            touchStart.current = null;
            const touch = event.changedTouches[0];
            if (!start || !touch || !hasNavigation) return;
            const dx = touch.clientX - start.x, dy = touch.clientY - start.y;
            if (Math.abs(dx) < 60 || Math.abs(dx) < Math.abs(dy) * 1.5) return;
            if (dx > 0) goPrevious(); else goNext();
          }}>
          {url && (
            <img
              key={displayedUrl}
              src={displayedUrl ?? undefined}
              onError={onDownloadError}
              alt={name}
              onLoad={(event) => {
                setNatural({
                  width: event.currentTarget.naturalWidth,
                  height: event.currentTarget.naturalHeight,
                });
              }}
              className="absolute left-1/2 top-1/2 max-h-none max-w-none object-contain transition-transform duration-200"
              style={imageStyle}
            />
          )}
          {hasNavigation && <>
            <button type="button" aria-label="Предыдущая фотография" title="Предыдущая фотография"
              disabled={busy || position === 0} onClick={goPrevious}
              className="absolute left-2 top-1/2 z-10 flex size-11 -translate-y-1/2 items-center justify-center rounded-full border border-media-foreground/20 bg-media-overlay text-media-foreground shadow-lg transition-colors hover:bg-media-overlay-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:cursor-not-allowed disabled:opacity-30 sm:left-4">
              <ChevronLeft className="size-6" aria-hidden="true"/>
            </button>
            <button type="button" aria-label="Следующая фотография" title="Следующая фотография"
              disabled={busy || position >= total - 1} onClick={goNext}
              className="absolute right-2 top-1/2 z-10 flex size-11 -translate-y-1/2 items-center justify-center rounded-full border border-media-foreground/20 bg-media-overlay text-media-foreground shadow-lg transition-colors hover:bg-media-overlay-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:cursor-not-allowed disabled:opacity-30 sm:right-4">
              <ChevronRight className="size-6" aria-hidden="true"/>
            </button>
          </>}
        </div>
        <div className="flex shrink-0 flex-wrap items-center justify-center gap-2 border-t px-3 py-3">
          <Button type="button" variant="outline" onClick={() => setRotation(v => v - 90)}>Повернуть влево</Button>
          <Button type="button" variant="outline" onClick={() => setRotation(v => v + 90)}>Повернуть вправо</Button>
          <Button type="button" variant="ghost" disabled={rotation === 0} onClick={() => setRotation(0)}>Сбросить</Button>
        </div>
      </DialogContent>
    </Dialog>
  );
}
