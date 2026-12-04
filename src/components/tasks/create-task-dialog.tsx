import { useEffect, useRef, useState, type FormEvent } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useQueryClient } from "@tanstack/react-query";
import { Download, ImagePlus, Loader2, Maximize2, RefreshCw, Trash2 } from "lucide-react";
import { toast } from "@/lib/toast";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { RequiredMark } from "@/components/ui/required-mark";
import { PriorityIcon } from "@/components/common";
import { Textarea } from "@/components/ui/textarea";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { createTask, createTaskWithDraft, fetchTasks, qk, type CatalogProductSuggestion } from "@/lib/api";
import { findActiveArticleConflict, isActiveArticleDuplicate } from "@/lib/task-errors";
import { PRIORITY_LABELS, ROUTE_LABELS } from "@/lib/labels";
import { PRIORITIES, type Priority } from "@/lib/types";
import { useCategories } from "@/hooks/use-data";
import { FileDropzone, UploadProgressOverlay, PHOTO_TILE_GRID_CLASS, type UploadItem } from "./upload";
import { useCreationDraftUploads } from "./create-task-upload";
import { ImageLightbox } from "@/components/image-lightbox";
import { fmtDateTime } from "@/lib/format";
import { ProductArticlePicker } from "./product-article-picker";

const empty = {
  category_id: "",
  ld_article: "",
  description: "",
  priority: "Medium" as Priority,
};

export function CreateTaskDialog({
  open,
  onOpenChange,
}: {
  open: boolean;
  onOpenChange: (v: boolean) => void;
}) {
  const categories = useCategories();
  const activeFunnels=categories.list.filter(category=>category.active && !category.deleted_at);
  const [form, setForm] = useState(empty);
  const [selectedProduct,setSelectedProduct]=useState<CatalogProductSuggestion|null>(null);
  const articleInput = useRef<HTMLInputElement>(null);
  // The timestamp displayed before saving is only an estimate.
  // PostgreSQL sets the immutable created_at value when the request is created.
  const [creationPreview, setCreationPreview] = useState(() => new Date());
  useEffect(() => {
    if (!open) return;
    const update = () => setCreationPreview(new Date());
    update();
    const interval = window.setInterval(update, 60_000);
    return () => window.clearInterval(interval);
  }, [open]);

  const [articleConflict, setArticleConflict] = useState<string | null>(null);
  const [attempted, setAttempted] = useState(false);
  const [busy, setBusy] = useState(false);
  const submittingRef=useRef(false);
  const [closing,setClosing]=useState(false);
  const queue = useCreationDraftUploads();
  const [previewId,setPreviewId]=useState<string|null>(null);
  const previewIndex=queue.items.findIndex(item=>item.id===previewId);
  const previewItem=previewIndex>=0?queue.items[previewIndex]:null;
  const qc = useQueryClient();
  const navigate = useNavigate();

  const set = <K extends keyof typeof form>(k: K, v: (typeof form)[K]) => {
    setForm((f) => ({ ...f, [k]: v }));
    if (k === "ld_article") {setArticleConflict(null);setSelectedProduct(null);}
    if (k === "category_id") setArticleConflict(null);
  };
  const selected = categories.map.get(form.category_id);
  const funnelInvalid=attempted&&!form.category_id;
  const articleInvalid = (attempted && (!selectedProduct ||
    selectedProduct.article!==form.ld_article)) || !!articleConflict;
  async function closeForm(){
    if(busy||closing||submittingRef.current)return;
    setClosing(true);
    try{
      await queue.discard();
      setPreviewId(null);
      setForm(empty);
      setSelectedProduct(null);
      setAttempted(false);
      setArticleConflict(null);
      onOpenChange(false);
    }catch(error){
      toast.error(error instanceof Error?error.message:
       "Не удалось удалить временные фотографии. Повторите отмену.");
    }finally{setClosing(false);}
  }

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    if(submittingRef.current||closing)return;
    setAttempted(true);
    setArticleConflict(null);
    if (!form.category_id) {toast.error("Выберите воронку");return;}
    if (!form.ld_article.trim()) { toast.error("Укажите артикул"); return; }
    if (!selectedProduct || selectedProduct.article!==form.ld_article) {
      toast.error("Выберите товар из подсказок каталога"); return;
    }
    if(queue.hasFailures){toast.error("Удалите или повторно загрузите фотографии с ошибками");return;}
    const hasReferences = queue.items.length > 0;
    if(queue.uploading||(hasReferences&&!queue.canSubmit)){
      toast.warning("Дождитесь завершения загрузки всех изображений");
      return;
    }
    const draftId=hasReferences?queue.getDraftId():null;
    if(hasReferences&&!draftId){toast.error("Не найден черновик загрузки. Повторите добавление фотографий");return;}
    submittingRef.current=true;
    setBusy(true);
    try {
      const payload = {
        category_id: form.category_id,
        ld_article: selectedProduct.article,
        description: form.description.trim(),
        priority: form.priority,
      };
      // No draft is needed if no manager photos were selected. This also
      // cleans up a draft when all selected photos were subsequently removed.
      if (!hasReferences) await queue.discard();
      const task = hasReferences
        ? await createTaskWithDraft(payload, draftId!)
        : await createTask(payload);
      // Images were already uploaded and registered in the creation
      // transaction. They are visible immediately on the saved task.
      queue.commit();
      setPreviewId(null);
      await qc.invalidateQueries({ queryKey: qk.tasks });
      toast.success(`Заявка №${task.number} создана`);
      setForm(empty);
      setSelectedProduct(null);
      setAttempted(false);
      setArticleConflict(null);
      onOpenChange(false);
      navigate({ to: "/tasks/$taskId", params: { taskId: task.id }, search: (prev) => ({ ...prev, action: undefined }), resetScroll: false });
    } catch (err) {
      if (isActiveArticleDuplicate(err)) {
        // The server protects uniqueness but intentionally does not disclose task
        // numbers in errors. Look up only tasks visible to this CRM session.
        let duplicateNumber: number | null = null;
        try {
          const visibleTasks = await fetchTasks();
          const duplicate = findActiveArticleConflict(
            visibleTasks, form.category_id, selectedProduct.article,
          );
          if (duplicate && Number.isSafeInteger(duplicate.number) && duplicate.number > 0) {
            duplicateNumber = duplicate.number;
          }
        } catch {
          // Keep the useful generic warning if the authorized lookup is unavailable.
        }
        const article = form.ld_article.trim();
        const category = selected?.name ?? "выбранной";
        const explanation = duplicateNumber !== null
          ? `Артикул «${article}» уже используется в незавершённой заявке №${duplicateNumber} категории «${category}». Откройте заявку №${duplicateNumber} в списке или измените артикул.`
          : `Артикул «${article}» уже используется в незавершённой заявке категории «${category}». Откройте существующую заявку в списке или измените артикул.`;
        setArticleConflict(explanation);
        toast.warning(duplicateNumber !== null
          ? `Такой артикул уже есть в активной заявке №${duplicateNumber} этой категории`
          : "Такой артикул уже есть в активной заявке этой категории");
        articleInput.current?.focus({ preventScroll: true });
        articleInput.current?.scrollIntoView({ block: "center", behavior: "smooth" });
      } else {
        toast.error(err instanceof Error ? err.message : "Не удалось создать заявку");
      }
    } finally {
      submittingRef.current=false;
      setBusy(false);
    }
  }

  return (
    <Dialog open={open} onOpenChange={v=>{
      if(!v){void closeForm();}
      else onOpenChange(true);
    }}>
      <DialogContent
        className="flex h-[min(92dvh,860px)] w-[calc(100vw-2rem)] max-w-3xl flex-col gap-0 overflow-hidden p-0 sm:rounded-xl"
        onInteractOutside={(event) => { if (busy||closing) event.preventDefault(); }}
        onEscapeKeyDown={(event) => { if (busy||closing) event.preventDefault(); }}
      >
        <DialogHeader className="shrink-0 border-b px-5 py-4 pr-12">
          <div className="flex flex-wrap items-center justify-between gap-2 pr-3">
            <DialogTitle>Новая заявка</DialogTitle>
            <span className="text-xs text-muted-foreground" title="Точная дата будет установлена сервером при создании">
              Дата создания: <time dateTime={creationPreview.toISOString()}>{fmtDateTime(creationPreview.toISOString())}</time>
            </span>
          </div>
          <DialogDescription className="sr-only">Создание заявки</DialogDescription>
        </DialogHeader>
        <form id="create-task" noValidate onSubmit={onSubmit} className="min-h-0 flex-1 space-y-4 overflow-y-auto p-5">
          <div className="space-y-1.5">
            <Label htmlFor="create-category">Воронка<RequiredMark /></Label>
            <Select required value={form.category_id} onValueChange={value=>set("category_id",value)}>
              <SelectTrigger id="create-category" aria-label="Воронка" aria-invalid={funnelInvalid}>
                <SelectValue placeholder={categories.isPending?"Загрузка…":"Выберите воронку"}/>
              </SelectTrigger>
              <SelectContent>
                {activeFunnels.map(category=>(
                  <SelectItem key={category.id} value={category.id}>
                    {category.name} · {ROUTE_LABELS[category.route]} · {category.deadline_days} дн.
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
            {funnelInvalid&&<p role="alert" className="text-xs text-tone-danger">Выберите воронку</p>}
            {categories.error&&<p className="text-xs text-tone-danger">{(categories.error as Error).message}</p>}
            {!categories.isPending&&!activeFunnels.length&&<p className="text-xs text-muted-foreground">
              Нет активных воронок — обратитесь к руководителю.
            </p>}
            {selected?.instructions&&<p className="whitespace-pre-wrap rounded-md bg-muted p-2 text-xs text-muted-foreground">
              {selected.instructions}
            </p>}
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="ld">Артикул<RequiredMark /></Label>
            <ProductArticlePicker
              value={form.ld_article} selected={selectedProduct}
              inputRef={articleInput} disabled={busy||closing}
              invalid={articleInvalid}
              {...(articleConflict?{describedBy:"ld-duplicate-error"}:{})}
              onChange={value=>set("ld_article",value)}
              onSelect={product=>{
                setForm(current=>({...current,ld_article:product.article}));
                setSelectedProduct(product);setArticleConflict(null);
              }}/>
            {articleConflict ? <p id="ld-duplicate-error" role="alert" className="text-xs text-tone-danger">{articleConflict}</p>
              : articleInvalid && <p role="alert" className="text-xs text-tone-danger">
                {form.ld_article?"Выберите товар из подсказок каталога":"Укажите артикул"}
              </p>}
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="purl">Ссылка на товар</Label>
            <output id="purl" aria-label="Ссылка на товар" aria-live="polite"
              className="pointer-events-none flex min-h-9 w-full cursor-default select-none items-center overflow-hidden rounded-md border border-input bg-muted/30 px-3 py-1 text-sm text-foreground">
              <span className={selectedProduct?"min-w-0 truncate":"min-w-0 truncate text-muted-foreground"}>
                {selectedProduct?.product_url??"Заполнится после выбора артикула"}
              </span>
            </output>
            {selectedProduct&&<p className="text-xs text-muted-foreground">
              Категория товара: {selectedProduct.category}
            </p>}
          </div>
          <div className="space-y-1.5">
            <Label>Приоритет</Label>
            <Select value={form.priority} onValueChange={(v) => set("priority", v as Priority)}>
              <SelectTrigger aria-label="Приоритет">
                <SelectValue>
                  <span className="inline-flex items-center gap-2">
                    <PriorityIcon priority={form.priority} decorative />
                    {PRIORITY_LABELS[form.priority]}
                  </span>
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                {PRIORITIES.map((p) => (
                  <SelectItem key={p} value={p}>
                    <span className="inline-flex items-center gap-2">
                      <PriorityIcon priority={p} decorative />
                      {PRIORITY_LABELS[p]}
                    </span>
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="desc">Описание задачи</Label>
            <Textarea id="desc" rows={4} value={form.description} onChange={(e) => set("description", e.target.value)} />
          </div>
          <div className="space-y-2">
            <FileDropzone
              galleryTitle="Референсы менеджера (необязательно)"
              galleryCount={queue.items.length}
              galleryPastePriority
              galleryCollapsible={false}
              onFiles={queue.addFiles}
              disabled={busy||closing}
              accept="image/jpeg,image/png,image/webp,image/gif"
              hint="Перетащите изображения сюда или нажмите Ctrl+V"
            >
              {queue.items.length > 0 && (
                <div className={PHOTO_TILE_GRID_CLASS}>
                  {queue.items.map((item,index) => (
                    <SelectedImage
                      key={item.id}
                      file={item.file}
                      upload={item}
                      number={index+1}
                      disabled={busy||closing}
                      onOpen={()=>setPreviewId(item.id)}
                      onRemove={()=>{void queue.remove(item.id).catch(error=>
                        toast.error(error instanceof Error?error.message:
                         "Не удалось удалить фотографию"));}}
                      onRetry={()=>{void queue.retry(item.id).catch(error=>
                        toast.error(error instanceof Error?error.message:
                         "Не удалось повторить загрузку"));}}
                    />
                  ))}
                </div>
              )}
              {queue.uploading && <p role="status" className="text-xs text-muted-foreground">
                Фотографии загружаются на сервер. Создать заявку можно после завершения загрузки.
              </p>}
              {queue.hasFailures && <p role="alert" className="text-xs text-tone-danger">
                Не удалось загрузить часть фотографий. Повторите загрузку или удалите их.
              </p>}
            </FileDropzone>
          </div>
        </form>
        <DialogFooter className="shrink-0 border-t bg-background p-4">
          <Button variant="outline" type="button" onClick={()=>{void closeForm()}} disabled={busy||closing}>
            Отмена
          </Button>
          <Button type="submit" form="create-task" disabled={busy||closing||queue.uploading||queue.hasFailures}>
            {(busy||closing) && <Loader2 className="animate-spin" />}
            {queue.uploading?"Загрузка фотографий…":"Создать заявку"}
          </Button>
        </DialogFooter>
      </DialogContent>
      <ImageLightbox
        url={previewItem?.preview??null}
        name={previewItem?.name??"Референс менеджера"}
        position={Math.max(0,previewIndex)}
        total={queue.items.length}
        onClose={()=>setPreviewId(null)}
        onPrevious={queue.items.length>1 ? ()=>setPreviewId(queue.items[previewIndex-1]?.id??null):undefined}
        onNext={queue.items.length>1 ? ()=>setPreviewId(queue.items[previewIndex+1]?.id??null):undefined}
        busy={busy||closing}
      />
    </Dialog>
  );
}

function SelectedImage({file,onOpen,onRetry,onRemove,disabled,upload,number}:{
 file:File;onOpen:()=>void;onRetry:()=>void;onRemove:()=>void;
 disabled:boolean;upload:UploadItem;number:number;
}){
 const url=upload.preview??null;
 return <>
  <div className="min-w-0 overflow-hidden rounded-lg border bg-card">
   <div className="relative aspect-[3/2] w-full overflow-hidden bg-muted/20"
     title={"Фото #"+number+" · "+file.name}>
    {url?<>
     <img src={url} alt={file.name} className="h-full w-full object-cover"/>
     <button type="button" onClick={onOpen}
      title="Открыть фотографию" aria-label={"Просмотреть фото "+file.name}
      disabled={disabled}
      className="absolute right-2 top-2 z-10 flex size-6 items-center justify-center rounded-md border border-media-foreground/15 bg-media-overlay text-media-foreground shadow-sm hover:bg-media-overlay-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:opacity-50">
      <Maximize2 className="size-3.5" aria-hidden="true"/>
     </button>
    </>:<div className="flex h-full items-center justify-center">
      <ImagePlus className="size-6 text-muted-foreground"/>
     </div>}
    <UploadProgressOverlay item={upload}/>
   </div>
   <div className="flex min-h-9 items-center justify-end gap-0.5 px-1.5 py-1">
    {upload.stage==="error"&&
     <Button type="button" size="icon" variant="ghost" className="size-7"
      disabled={disabled} onClick={onRetry}
      title="Повторить загрузку" aria-label={"Повторить загрузку "+file.name}>
      <RefreshCw className="size-4" aria-hidden="true"/>
     </Button>}
    {url&&<Button type="button" size="icon" variant="ghost" className="size-7"
     disabled={disabled} title="Скачать фотографию" aria-label={"Скачать фото "+file.name}
     onClick={()=>{
      const anchor=document.createElement("a");
      anchor.href=url;
      anchor.download=file.name;
      anchor.click();
     }}>
     <Download className="size-4" aria-hidden="true"/>
    </Button>}
    <Button type="button" size="icon" variant="ghost"
     className="size-7 text-muted-foreground hover:text-destructive"
     disabled={disabled} onClick={onRemove}
     title="Удалить фотографию" aria-label={"Удалить фото "+file.name}>
     <Trash2 className="size-4" aria-hidden="true"/>
    </Button>
   </div>
  </div>
 </>;
}
