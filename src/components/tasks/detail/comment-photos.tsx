import { useEffect, useRef, useState, type DragEvent, type ClipboardEvent } from "react";
import { Download, Paperclip, X } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { ImageLightbox } from "@/components/image-lightbox";
import { SignedAssetImage } from "@/components/tasks/signed-asset-image";
import { signedUrl } from "@/lib/api";
import { MAX_PHOTO_BYTES, MAX_PHOTOS_PER_KIND, PHOTO_MIME_TYPES } from "@/lib/upload-limits";
import { toast } from "@/lib/toast";
import type { TaskCommentPhoto } from "@/lib/types";
import { cn } from "@/lib/utils";

type PendingPhoto = { id: string; file: File; preview: string };
const supported = (file: File) =>
  PHOTO_MIME_TYPES.includes(file.type as typeof PHOTO_MIME_TYPES[number]) &&
  file.size > 0 && file.size <= MAX_PHOTO_BYTES;

/** Compact ChatGPT-style comment composer: attach, paste or drop before sending. */
export function CommentPhotoComposer({
  value, onChange, onSend, disabled = false, allowAttachments = true,
  label = "Новый комментарий",
  placeholder = "Напишите комментарий или приложите фотографии…",
  errorPrefix = "",
}: {
  value: string;
  onChange: (text: string) => void;
  onSend: (files: File[]) => Promise<void> | void;
  disabled?: boolean;
  allowAttachments?: boolean;
  label?: string;
  placeholder?: string;
  errorPrefix?: string;
}) {
  const [photos, setPhotos] = useState<PendingPhoto[]>([]);
  const [sending, setSending] = useState(false);
  const [over, setOver] = useState(false);
  const input = useRef<HTMLInputElement>(null);
  const previews = useRef<PendingPhoto[]>([]);
  previews.current = photos;
  useEffect(() => () => previews.current.forEach(photo => URL.revokeObjectURL(photo.preview)), []);
  useEffect(()=>{
    if(!allowAttachments)setPhotos(current=>{
      current.forEach(photo=>URL.revokeObjectURL(photo.preview));
      return [];
    });
  },[allowAttachments]);

  const notifyError = (message: string) => toast.error(errorPrefix ? `${errorPrefix}: ${message}` : message);
  const addFiles = (files: File[]) => {
    if (disabled || sending || !allowAttachments || !files.length) return;
    const rejected = files.filter(file => !supported(file));
    if (rejected.length) notifyError("Допустимы JPG, PNG, WebP, GIF — до 15 МБ каждый");
    const valid = files.filter(supported);
    const remaining = Math.max(0, MAX_PHOTOS_PER_KIND - photos.length);
    if (valid.length > remaining) notifyError(`Не более ${MAX_PHOTOS_PER_KIND} фотографий в одном комментарии`);
    const next = valid.slice(0, remaining).map(file => ({
      id: crypto.randomUUID(), file, preview: URL.createObjectURL(file),
    }));
    if (next.length) setPhotos(current => [...current, ...next]);
  };
  const removePhoto = (id: string) => {
    setPhotos(current => current.filter(photo => {
      if (photo.id === id) URL.revokeObjectURL(photo.preview);
      return photo.id !== id;
    }));
  };
  const onPaste = (event: ClipboardEvent<HTMLDivElement>) => {
    if (disabled || sending || !allowAttachments) return;
    const files = Array.from(event.clipboardData?.items ?? [])
      .filter(item => item.kind === "file" && item.type.startsWith("image/"))
      .map(item => item.getAsFile())
      .filter((file): file is File => file !== null);
    if (!files.length) return;
    event.preventDefault();
    event.stopPropagation();
    addFiles(files);
  };
  const onDrop = (event: DragEvent<HTMLDivElement>) => {
    event.preventDefault();
    event.stopPropagation();
    setOver(false);
    addFiles(Array.from(event.dataTransfer.files ?? []));
  };
  const send = async () => {
    if (disabled || sending || (!value.trim() && !(allowAttachments && photos.length))) return;
    setSending(true);
    try {
      await onSend(allowAttachments?photos.map(photo => photo.file):[]);
      photos.forEach(photo => URL.revokeObjectURL(photo.preview));
      setPhotos([]);
    } catch (e) {
      const message = e instanceof Error ? e.message : "Не удалось отправить комментарий";
      notifyError(message);
    } finally { setSending(false); }
  };

  return <div onPaste={onPaste} onDrop={onDrop}
    onDragOver={event => { if(allowAttachments){event.preventDefault(); if (!disabled && !sending) setOver(true);} }}
    onDragLeave={event => { if (!event.currentTarget.contains(event.relatedTarget as Node)) setOver(false); }}
    className={cn("rounded-2xl border bg-background/90 p-2 shadow-sm transition-colors focus-within:border-primary/60",
      over && "border-primary bg-accent/30")}>
    {allowAttachments && photos.length > 0 && <div className="mb-2 flex flex-wrap gap-2 p-1" aria-label="Фотографии для отправки">
      {photos.map(photo => <div key={photo.id}
        className="group relative h-20 w-20 overflow-hidden rounded-xl border bg-muted">
        <img src={photo.preview} alt={photo.file.name} className="h-full w-full object-cover"/>
        <button type="button" disabled={disabled || sending}
          aria-label={`Убрать ${photo.file.name}`} title="Убрать фотографию"
          onClick={() => removePhoto(photo.id)}
          className="absolute right-1 top-1 flex size-6 items-center justify-center rounded-full bg-background/90 text-foreground shadow-sm hover:bg-background">
          <X className="size-3.5" aria-hidden="true"/>
        </button>
      </div>)}
    </div>}
    <Textarea aria-label={label} placeholder={placeholder}
      value={value} disabled={disabled || sending} maxLength={10000} rows={2}
      className="min-h-[64px] resize-none border-0 bg-transparent shadow-none focus-visible:ring-0"
      onChange={event => onChange(event.target.value)}
      onKeyDown={event => {
        if (event.key === "Enter" && (event.ctrlKey || event.metaKey)) {
          event.preventDefault();
          void send();
        }
      }}/>
    <div className="flex flex-wrap items-center justify-between gap-2 px-1 pb-1">
      {allowAttachments && <div className="flex min-w-0 items-center gap-1.5">
        <Button type="button" variant="ghost" size="icon" title="Прикрепить фотографии"
          aria-label="Прикрепить фотографии" disabled={disabled || sending || photos.length >= MAX_PHOTOS_PER_KIND}
          onClick={() => input.current?.click()}>
          <Paperclip className="size-4" aria-hidden="true"/>
        </Button>
        <span className="text-[11px] text-muted-foreground">
          {photos.length ? `${photos.length}/${MAX_PHOTOS_PER_KIND} фото` : "Фото до 15 МБ · Ctrl+V"}
        </span>
        <input ref={input} type="file" multiple accept={PHOTO_MIME_TYPES.join(",")}
          className="sr-only" tabIndex={-1} disabled={disabled || sending}
          aria-label="Выбрать фотографии комментария"
          onChange={event => {
            addFiles(Array.from(event.target.files ?? []));
            event.target.value = "";
          }}/>
      </div>}
      <div className="flex justify-end">
        <Button type="button" size="sm" disabled={disabled || sending || (!value.trim() && !(allowAttachments && photos.length))}
          onClick={() => { void send(); }}>
          {sending ? "Отправка…" : "Отправить"}
        </Button>
      </div>
    </div>
  </div>;
}

/** Fetch short-lived signed URLs only after comment permissions were checked. */
export function CommentPhotoGrid({ photos }: { photos?: readonly TaskCommentPhoto[] | undefined }) {
  const [viewing, setViewing] = useState<{ url: string; name: string; path: string; index: number } | null>(null);
  const [loading,setLoading] = useState(false);
  const request = useRef(0);
  if (!photos?.length) return null;
  const openAt = (index: number) => {
    const photo = photos[index];
    if (!photo) return;
    const sequence = ++request.current;
    setLoading(true);
    void signedUrl(photo.storage_path).then(url => {
      if(sequence===request.current)setViewing({url,name:photo.filename,path:photo.storage_path,index});
    }).catch(() => {
      if(sequence===request.current)toast.error("Не удалось открыть фотографию");
    }).finally(()=>{if(sequence===request.current)setLoading(false)});
  };
  const close = () => {request.current++;setLoading(false);setViewing(null)};
  const download = (photo: TaskCommentPhoto) => {
    void signedUrl(photo.storage_path,photo.filename).then(url=>{
      const link=document.createElement("a");
      link.href=url;link.rel="noopener noreferrer";link.target="_blank";link.click();
    }).catch(()=>toast.error("Не удалось скачать фотографию"));
  };
  return <>
    <div className="mt-2 flex flex-wrap gap-2" aria-label="Прикреплённые фотографии">
      {photos.map((photo,index) => <div key={photo.id ?? photo.storage_path}
        className="shrink-0 rounded-xl border bg-card p-1">
       <button type="button"
        onClick={() => openAt(index)}
        aria-label={`Открыть фотографию ${photo.filename}`}
        className="relative flex size-24 items-center justify-center overflow-hidden rounded-lg bg-muted/40 hover:ring-1 hover:ring-primary/70 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
        <SignedAssetImage path={photo.storage_path} alt={photo.filename}
          className="h-full w-full object-cover"
          placeholderClassName="size-5 text-muted-foreground"/>
       </button>
       <div className="mt-1 flex justify-end">
        <Button type="button" size="icon" variant="ghost" className="size-7"
         title="Скачать фотографию" aria-label={`Скачать фото ${photo.filename}`}
         onClick={()=>download(photo)}>
         <Download className="size-4" aria-hidden="true"/>
        </Button>
       </div>
      </div>)}
    </div>
    <ImageLightbox url={viewing?.url ?? null} name={viewing?.name ?? "Фотография"}
      sourcePath={viewing?.path} onClose={close}
      position={viewing?.index??0} total={photos.length} busy={loading}
      onPrevious={photos.length>1?()=>openAt((viewing?.index??0)-1):undefined}
      onNext={photos.length>1?()=>openAt((viewing?.index??0)+1):undefined}
      />
  </>;
}
