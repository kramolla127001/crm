import { useEffect, useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Image as ImageIcon } from "lucide-react";
import { fetchKanbanCovers } from "@/lib/api";
import type { Task } from "@/lib/types";

/**
 * Loads previews only near the viewport, via the access-checked
 * bulk Kanban cover RPC. The edge service signs authorized Storage paths.
 */
export function KanbanCardCover({ task }: { task: Task }) {
  const root = useRef<HTMLDivElement>(null);
  const [nearViewport, setNearViewport] = useState(false);
  const [brokenImage, setBrokenImage] = useState(false);

  useEffect(() => {
    if (nearViewport || task.photo_count < 1) return;
    const element = root.current;
    if (!element) return;
    if (typeof IntersectionObserver === "undefined") {
      setNearViewport(true);
      return;
    }
    const observer = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.isIntersecting)) {
        setNearViewport(true);
        observer.disconnect();
      }
    }, { rootMargin: "240px" });
    observer.observe(element);
    return () => observer.disconnect();
  }, [nearViewport, task.photo_count]);

  const shouldFetch = nearViewport && task.photo_count > 0;
  // One permission-checked batch lookup and Storage batch sign, rather than
  // fetching slots, versions and signed URLs separately for each thumbnail.
  const covers=useQuery({
    queryKey:["kanban-cover-url",task.id,task.status],
    queryFn:()=>fetchKanbanCovers([task.id]),
    enabled:shouldFetch,
    staleTime:60_000,
    retry:1,
  });
  const url=covers.data?.[task.id];
  useEffect(()=>{setBrokenImage(false)},[url]);
  const showImage=!!url&&!brokenImage;
  const loading=shouldFetch&&covers.isPending;

  return (
    <div ref={root} className="relative aspect-[3/2] w-full overflow-hidden rounded-lg bg-muted/40">
      {showImage ? (
        <img
          src={url}
          alt={`Фото заявки №${task.number}`}
          loading="lazy"
          draggable={false}
          onError={() => setBrokenImage(true)}
          className="h-full w-full object-cover transition-transform duration-300 group-hover:scale-[1.035]"
        />
      ) : (
        <div className="flex h-full w-full flex-col items-center justify-center gap-2 bg-gradient-to-br from-primary/10 via-muted/70 to-primary/5 text-muted-foreground">
          <span className="flex size-12 items-center justify-center rounded-2xl border border-border/60 bg-background/35">
            <ImageIcon className="size-6 opacity-75" aria-hidden="true"/>
          </span>
          <span className="px-3 text-center text-xs">
            {loading ? "Загружаем превью…" : task.photo_count > 0 ? "Нет доступного превью" : "Фотографии пока не добавлены"}
          </span>
        </div>
      )}
    </div>
  );
}
