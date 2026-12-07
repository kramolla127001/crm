// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { TaskPhotoCard } from "@/components/tasks/task-photo-card";
import { FileDropzone } from "@/components/tasks/upload";
import { ArchivePhotoCard } from "@/components/tasks/archive-photo-card";
// Verify that the thumbnail requests the selected Storage version.
vi.mock("@/components/tasks/signed-asset-image",()=>({
 SignedAssetImage:({path,alt,className}:{path:string;alt:string;className?:string})=>
  <img src={path} alt={alt} className={className} data-testid="version-thumbnail"/>,
}));
import { PHOTO_DETAIL_GRID_CLASS, PHOTO_TILE_GRID_CLASS, type UploadItem } from "@/components/tasks/upload";
import type { AssetSlot, AssetVersion, Profile, TaskStatus } from "@/lib/types";

afterEach(cleanup);

const v:AssetVersion={id:"ver-1",slot_id:"slot-1",version_number:1,storage_path:"image.png",
 filename:"photo.png",mime_type:"image/png",created_by:"user-1",created_at:"2026-11-16T10:00:00Z"};
const slot:AssetSlot={id:"slot-1",task_id:"task",kind:"stylist_reference",slot_number:1,
 review_state:"pending",current_version_id:"ver-1",created_at:"2026-11-16T10:00:00Z",current:v,versions:[v]};
const editor:Profile={id:"user-1",full_name:"Анна Сидорова",telegram:null,active:true,role:"superuser"};
const renderPhoto=(canReplace=true,canRemove=true,photoSlot=slot,taskStatus:TaskStatus="stylist")=>{
 const onOpen=vi.fn(),onDownload=vi.fn(),onReplace=vi.fn(),onRemove=vi.fn(),onViewVersion=vi.fn();
 render(<TaskPhotoCard slot={photoSlot} taskStatus={taskStatus} preview={<img src="/photo.png" alt="Превью"/>}
  profiles={new Map([["user-1",editor]])} canReplace={canReplace} canRemove={canRemove}
  onOpen={onOpen} onDownload={onDownload} onReplace={onReplace}
  onRemove={onRemove} onViewVersion={onViewVersion}/>);
 return {onOpen,onDownload,onReplace,onRemove,onViewVersion};
};

describe("Task materials photo card",()=>{
 it("uses compact photo cards with at least five columns on a normal desktop modal",()=>{
  expect(PHOTO_TILE_GRID_CLASS).toContain("7.25rem");
  expect(PHOTO_DETAIL_GRID_CLASS).toContain("9.5rem");
  expect(PHOTO_DETAIL_GRID_CLASS).toContain("auto-fill");
  expect(PHOTO_DETAIL_GRID_CLASS).toContain("items-start");
  // A desktop gallery has roughly 840px available; five 152px photo cards
  // plus four gaps fit without hiding photo controls.
  const availableWidth=840, minCardWidth=9.5*16, gap=2*4;
  expect(5*minCardWidth+4*gap).toBeLessThanOrEqual(availableWidth);
 });
 it("shows compact reference card without version/status badges or replacement control",()=>{
  const callbacks=renderPhoto();
  expect(screen.getByRole("img",{name:"Превью"})).toBeInTheDocument();
  // Filename remains accessible to file actions but not shown in the footer.
  expect(screen.queryByText("photo.png")).not.toBeInTheDocument();
  expect(screen.queryByText("Ожидает")).not.toBeInTheDocument();
  expect(screen.queryByTestId("photo-version-badge")).not.toBeInTheDocument();
  expect(screen.queryByText("История (1)")).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Просмотреть фото photo.png"}));
  expect(callbacks.onOpen).toHaveBeenCalledOnce();
  expect(callbacks.onDownload).not.toHaveBeenCalled();
  expect(callbacks.onRemove).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button",{name:"Скачать фото photo.png"}));
  fireEvent.click(screen.getByRole("button",{name:"Удалить фото photo.png"}));
  expect(callbacks.onDownload).toHaveBeenCalledWith(v);
  expect(callbacks.onRemove).toHaveBeenCalledOnce();
  expect(screen.queryByRole("button",{name:/Заменить фотографию/})).not.toBeInTheDocument();
 });
 it("shows replacement upload progress directly over its existing photo, not in a separate list",()=>{
  const pending:UploadItem={
   id:"replacement-1",kind:"design",file:new File(["photo"],"updated.png",{type:"image/png"}),
   replacingSlotId:slot.id,name:"updated.png",size:5,progress:64,stage:"upload",
   preview:"blob:replacement",
  };
  const handlers={onOpen:vi.fn(),onDownload:vi.fn(),onReplace:vi.fn(),onRemove:vi.fn(),onViewVersion:vi.fn()};
  const {container}=render(<TaskPhotoCard
   slot={{...slot,kind:"design",review_state:"rejected"}}
   taskStatus="design_rework" preview={<img src="/photo.png" alt="Превью"/>}
   replacing={pending} profiles={new Map([["user-1",editor]])} canReplace canRemove={false}
   {...handlers}/>);
  const card=container.querySelector("article");
  expect(card).not.toBeNull();
  expect(card).toContainElement(screen.getByRole("img",{name:"Превью"}));
  const progress=screen.getByRole("progressbar",{name:"Загрузка updated.png"});
  expect(card).toContainElement(progress);
  expect(progress).toHaveAttribute("aria-valuenow","64");
  expect(screen.getByText("Загрузка 64%")).toBeInTheDocument();
  expect(container.querySelector("ul")).not.toBeInTheDocument();
 });
 it("shows only the current version; clicking it does not open the viewer",()=>{
  const old={...v,id:"old",version_number:1};
  const now={...v,id:"current",version_number:2};
  const callbacks=renderPhoto(true,true,{...slot,kind:"ai",current:now,versions:[old,now]},"rework");
  expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v2");
  expect(screen.queryByText(/История \(/)).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Просмотреть версию 1 файла photo.png"})).not.toBeInTheDocument();
  const photo=screen.getByRole("button",{name:"Фотография photo.png"});
  expect(photo).toHaveAttribute("title","Фото #1 · photo.png");
  expect(photo).toHaveAttribute("tabindex","-1");
  fireEvent.click(photo);
  expect(callbacks.onOpen).not.toHaveBeenCalled();
  expect(callbacks.onReplace).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button",{name:"Просмотреть фото photo.png"}));
  expect(callbacks.onOpen).toHaveBeenCalledOnce();
 });
 it("preserves review badges without offering replacement before rework",()=>{
  const candidate:AssetSlot={...slot,kind:"ai",review_state:"rejected"};
  const {onReplace}=renderPhoto(true,false,candidate,"review");
  expect(screen.getByRole("img",{name:"Статус изображения: На доработке"})).toBeInTheDocument();
  expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v1");
  expect(screen.queryByRole("button",{name:/Заменить фотографию/})).not.toBeInTheDocument();
  expect(screen.queryByLabelText("Выбрать замену для photo.png")).not.toBeInTheDocument();
  expect(onReplace).not.toHaveBeenCalled();
 });
 it("hides replacement and deletion when the workflow forbids them",()=>{
  renderPhoto(false,false);
  expect(screen.queryByRole("button",{name:"Заменить фотографию"})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Удалить фото photo.png"})).not.toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Скачать фото photo.png"})).toBeInTheDocument();
 });
});

describe("Rejected photo rework presentation",()=>{
 const renderStatus=(reviewState:AssetSlot["review_state"],canReplace=true,taskStatus:TaskStatus="rework")=>{
  const current={...slot,kind:"ai" as const,review_state:reviewState};
  const handlers={onOpen:vi.fn(),onDownload:vi.fn(),onReplace:vi.fn(),onRemove:vi.fn(),onViewVersion:vi.fn()};
  const view=render(<TaskPhotoCard slot={current} taskStatus={taskStatus} preview={<img src="/photo.png" alt="Превью"/>}
   profiles={new Map([["user-1",editor]])} canReplace={canReplace} canRemove={false}
   {...handlers}/>);
  return {...handlers,...view};
 };

 it("highlights only revised (v2+) photos awaiting approval in creator and design review",()=>{
  const revised={...v,id:"v2",version_number:2};
  const newer={...v,id:"v3",version_number:3};
  for(const [kind,status] of [["ai","review"],["design","design_review"]] as const){
   for(const current of [v,revised,newer]){
    const candidate:AssetSlot={...slot,kind,current,current_version_id:current.id,
     versions:[current],review_state:"pending"};
    const view=render(<TaskPhotoCard slot={candidate} taskStatus={status}
     preview={<img src="/photo.png" alt="Превью"/>}
     profiles={new Map([[editor.id,editor]])} canReplace={false} canRemove={false}
     onOpen={vi.fn()} onDownload={vi.fn()} onReplace={vi.fn()}
     onRemove={vi.fn()} onViewVersion={vi.fn()}/>);
    const cls=view.container.querySelector('[data-review-state="pending"]')?.className??"";
    if(current.version_number>=2){
     expect(cls).toContain("border-tone-warn/90");
     expect(cls).toContain("ring-tone-warn/30");
    }else{
     expect(cls).toContain("border-border/80");
     expect(cls).not.toContain("border-tone-warn/90");
    }
    // The clock stays visible even when the first version has a neutral frame.
    expect(screen.getByRole("img",{name:"Статус изображения: Ожидает"})).toBeInTheDocument();
    view.unmount();
   }
  }
 });
 it("keeps approved and rejected colors, and never tints photos outside review",()=>{
  const revised={...v,id:"v2",version_number:2};
  for(const [state,style] of [["approved","border-tone-success"],
   ["rejected","border-tone-danger"]] as const){
   const candidate={...slot,kind:"ai" as const,current:revised,
    current_version_id:revised.id,review_state:state};
   const view=render(<TaskPhotoCard slot={candidate} taskStatus="review"
    preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map([[editor.id,editor]])}
    canReplace={false} canRemove={false} onOpen={vi.fn()} onDownload={vi.fn()}
    onReplace={vi.fn()} onRemove={vi.fn()} onViewVersion={vi.fn()}/>);
   const cls=view.container.querySelector("article")?.className??"";
   expect(cls).toContain(style);
   expect(cls).not.toContain("border-tone-warn/90");
   view.unmount();
  }
  for(const [kind,status] of [["ai","in_progress"],["ai","rework"],
   ["design","design"],["design","design_rework"],
   ["test_screenshot","testing"]] as const){
   const candidate={...slot,kind,current:revised,
    current_version_id:revised.id,review_state:"pending" as const};
   const view=render(<TaskPhotoCard slot={candidate} taskStatus={status}
    preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map([[editor.id,editor]])}
    canReplace={false} canRemove={false} onOpen={vi.fn()} onDownload={vi.fn()}
    onReplace={vi.fn()} onRemove={vi.fn()} onViewVersion={vi.fn()}/>);
   const cls=view.container.querySelector("article")?.className??"";
   expect(cls).toContain("border-border/80");
   expect(cls).not.toContain("border-tone-warn/90");
   view.unmount();
  }
 });

 it("shows a replacement action under the rejected photo while keeping preview accessible",()=>{
  const handlers=renderStatus("rejected");
  expect(screen.getByRole("button",{name:"Заменить фотографию photo.png"})).toBeInTheDocument();
  const photo=screen.getByRole("button",{name:"Фотография photo.png"});
  expect(photo).toHaveAttribute("title","Фото #1 · photo.png");
  fireEvent.click(photo);
  expect(handlers.onOpen).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button",{name:"Просмотреть фото photo.png"}));
  expect(handlers.onOpen).toHaveBeenCalledOnce();
  expect(handlers.onReplace).not.toHaveBeenCalled();
 });
 it("supports dropping a new image on the rejected preview without uploading a new slot",()=>{
  const handlers=renderStatus("rejected");
  const file=new File(["image"],"dropped.png",{type:"image/png"});
  fireEvent.drop(screen.getByRole("button",{name:"Фотография photo.png"}),{dataTransfer:{files:[file]}});
  expect(handlers.onReplace).toHaveBeenCalledWith([file]);
 });

 it("keeps drop-to-correct on rework alongside the thumbnail replacement button",()=>{
  const handlers=renderStatus("pending");
  expect(screen.getByRole("button",{name:"Заменить фотографию photo.png"})).toBeInTheDocument();
  const file=new File(["replacement"],"fixed.png",{type:"image/png"});
  fireEvent.drop(screen.getByRole("button",{name:"Фотография photo.png"}),{
    dataTransfer:{files:[file]},
  });
  expect(handlers.onReplace).toHaveBeenCalledWith([file]);
 });
 it("does not offer replacement on a rejected image without upload permission",()=>{
  const handlers=renderStatus("rejected",false);
  expect(screen.queryByText("Необходимо заменить")).not.toBeInTheDocument();
  expect(screen.queryByLabelText("Выбрать замену для photo.png")).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Просмотреть фото photo.png"}));
  expect(handlers.onOpen).toHaveBeenCalledOnce();
  expect(handlers.onReplace).not.toHaveBeenCalled();
 });

 it("keeps approved photos hoverable and opens only through the expand button",()=>{
  const handlers=renderStatus("approved",false);
  expect(screen.queryByText("Необходимо заменить")).not.toBeInTheDocument();
  const photo=screen.getByRole("button",{name:"Фотография photo.png"});
  expect(photo).toHaveAttribute("title","Фото #1 · photo.png");
  fireEvent.click(photo);
  expect(handlers.onOpen).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button",{name:"Просмотреть фото photo.png"}));
  expect(handlers.onOpen).toHaveBeenCalledOnce();
 });
});

describe("Reviewer selection directly on materials",()=>{
 const setup=(selected:boolean,onToggleSelect=vi.fn())=>{
  const callbacks={onOpen:vi.fn(),onDownload:vi.fn(),onReplace:vi.fn(),onRemove:vi.fn(),onViewVersion:vi.fn()};
  render(<TaskPhotoCard slot={{...slot,kind:"ai"}} taskStatus="review" selected={selected} onToggleSelect={onToggleSelect}
   preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map([["user-1",editor]])}
   canReplace={false} canRemove={false} {...callbacks}/>);
  return {...callbacks,onToggleSelect};
 };
 it("clicking the photo toggles selection instead of opening the viewer",()=>{
  const c=setup(false);
  const photo=screen.getByRole("button",{name:"Выбрать фото photo.png"});
  expect(photo).toHaveAttribute("title","Фото #1 · photo.png");
  fireEvent.click(photo);
  expect(c.onToggleSelect).toHaveBeenCalledOnce();
  expect(c.onOpen).not.toHaveBeenCalled();
 });
 it("uses a border outline and accessible pressed state, without any checkbox",()=>{
  const c=setup(true);
  const photo=screen.getByRole("button",{name:"Снять выбор фото photo.png"});
  expect(photo).toHaveAttribute("aria-pressed","true");
  expect(photo.closest("article")).toHaveAttribute("data-selected","true");
  expect(photo.closest("article")?.className).toContain("ring-primary");
  expect(screen.queryByRole("checkbox")).not.toBeInTheDocument();
  fireEvent.click(photo);
  expect(c.onToggleSelect).toHaveBeenCalledOnce();
 });
 it("keeps unselected photos neutral without any tint overlay",()=>{
  const {container}=(()=>{setup(false);return {container:document.body};})();
  const card=container.querySelector("article[data-selected='false']");
  expect(card).not.toBeNull();
  expect(card?.className).not.toContain("ring-primary");
  expect(card?.querySelector("input[type='checkbox']")).toBeNull();
  expect(card?.querySelector(".bg-primary\\/15")).toBeNull();
 });
 it("the top-right icon still opens the preview",()=>{
  const c=setup(true);
  fireEvent.click(screen.getByRole("button",{name:"Просмотреть фото photo.png"}));
  expect(c.onOpen).toHaveBeenCalledOnce();
  expect(c.onToggleSelect).not.toHaveBeenCalled();
 });
 it("never shows a reviewer checkbox without a selection handler",()=>{
  renderPhoto(false,false);
  expect(screen.queryByRole("checkbox")).not.toBeInTheDocument();
 });
});

describe("Selecting an existing photo version for re-review",()=>{
 const old:AssetVersion={...v,id:"v1",version_number:1,filename:"old.png",
  storage_path:"old-storage",created_at:"2026-11-16T09:00:00Z"};
 const latest:AssetVersion={...v,id:"v2",version_number:2,filename:"latest.png",
  storage_path:"latest-storage",created_at:"2026-11-16T11:00:00Z"};
 const makeSlot=(kind:"ai"|"design",state:AssetSlot["review_state"]="rejected"):AssetSlot=>
  ({...slot,kind,review_state:state,current:latest,current_version_id:latest.id,
   versions:[old,latest]});
 const handlers=()=>({onOpen:vi.fn(),onDownload:vi.fn(),onReplace:vi.fn(),
  onRemove:vi.fn(),onViewVersion:vi.fn()});

 for(const [kind,status] of [["ai","rework"],["design","design_rework"]] as const){
  for(const state of ["pending","rejected"] as const){
   it(`selects the existing ${kind} file in ${state} rework without opening the picker`,async()=>{
    const actions=handlers(),onRestoreVersion=vi.fn(async()=>{});
    const props={slot:makeSlot(kind,state),taskStatus:status,
     preview:<img alt="Превью" src="/photo.png"/>,
     profiles:new Map([[editor.id,editor]]),
     canRestoreVersion:true,canReplace:state==="rejected",canRemove:false,
     onRestoreVersion,...actions};
    const view=render(<TaskPhotoCard {...props}/>);
    const picker=screen.queryByLabelText("Выбрать замену для latest.png") as HTMLInputElement|null;
    const clickPicker=picker?vi.spyOn(picker,"click"):null;
    fireEvent.keyDown(screen.getByRole("button",{name:"Выбрать версию фото latest.png"}),
     {key:"Enter",code:"Enter"});
    const menu=await screen.findByRole("menu");
    expect(menu).toHaveAttribute("data-side","right");
    const items=screen.getAllByRole("menuitem");
    expect(items).toHaveLength(2);
    expect(items[0]).toHaveTextContent("v2");
    expect(items[1]).toHaveTextContent("v1");
    expect(items[1]).toHaveTextContent("Автор: Анна Сидорова");
    fireEvent.click(screen.getByRole("menuitem",{name:/Выбрать версию 1/}));
    await waitFor(()=>{
     expect(onRestoreVersion).toHaveBeenCalledTimes(1);
     expect(onRestoreVersion).toHaveBeenCalledWith(old);
    });
    // The chooser is intentionally absent when replacement is not allowed.
    if(clickPicker)expect(clickPicker).not.toHaveBeenCalled();
    else expect(picker).toBeNull();
    expect(actions.onReplace).not.toHaveBeenCalled();
    expect(actions.onOpen).not.toHaveBeenCalled();
    // The selected version is immediately used for thumbnail, preview and download.
    expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v1");
    expect(screen.getByTestId("version-thumbnail")).toHaveAttribute("src",old.storage_path);
    fireEvent.click(screen.getByRole("button",{name:"Просмотреть фото old.png"}));
    expect(actions.onOpen).toHaveBeenCalledWith(old);

    // The server switches current_version_id to the EXISTING version, no v3.
    view.rerender(<TaskPhotoCard {...props}
     slot={{...makeSlot(kind,"pending"),current:old,current_version_id:old.id,
      versions:[old,latest]}}/>);
    expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v1");
   });
  }
 }
 it("does not launch the gallery add-file picker after choosing v1 from v2",async()=>{
  const onRestoreVersion=vi.fn(async()=>{}),onFiles=vi.fn();
  const actions=handlers();
  render(<FileDropzone galleryTitle="Креатор" galleryCount={1} onFiles={onFiles}>
   <TaskPhotoCard slot={makeSlot("ai")} taskStatus="rework"
    preview={<img alt="Превью" src="/photo.png"/>}
    profiles={new Map([[editor.id,editor]])}
    canRestoreVersion canReplace canRemove={false}
    onRestoreVersion={onRestoreVersion} {...actions}/>
  </FileDropzone>);
  const addInput=screen.getByLabelText("Выбрать файлы для загрузки") as HTMLInputElement;
  const addPicker=vi.spyOn(addInput,"click").mockImplementation(()=>{});
  fireEvent.keyDown(screen.getByRole("button",{name:"Выбрать версию фото latest.png"}),
   {key:"Enter",code:"Enter"});
  const item=await screen.findByRole("menuitem",{name:/Выбрать версию 1/});
  fireEvent.pointerDown(item);
  fireEvent.click(item);
  await waitFor(()=>expect(onRestoreVersion).toHaveBeenCalledWith(old));
  // Browser click-through after Radix unmounts its portalled menu must not
  // be interpreted as a fresh click to upload a new image.
  fireEvent.click(screen.getByRole("group",{name:"Зона фотографий: Креатор"}),{detail:1});
  expect(addPicker).not.toHaveBeenCalled();
  expect(onFiles).not.toHaveBeenCalled();
  expect(actions.onReplace).not.toHaveBeenCalled();
  expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v1");
  // A subsequent deliberate gesture on real free space must still work.
  const zone=screen.getByRole("group",{name:"Зона фотографий: Креатор"});
  fireEvent.pointerDown(zone);
  fireEvent.click(zone,{detail:1});
  expect(addPicker).toHaveBeenCalledTimes(1);
 });

 it("lets the eye icon inspect an older version without restoring it",async()=>{
  const actions=handlers(),onRestoreVersion=vi.fn(async()=>{});
  render(<TaskPhotoCard slot={makeSlot("ai")} taskStatus="rework"
   preview={<img alt="Превью" src="/photo.png"/>}
   profiles={new Map([[editor.id,editor]])} canReplace={false}
   canRemove={false} canRestoreVersion onRestoreVersion={onRestoreVersion}
   {...actions}/>);
  fireEvent.keyDown(screen.getByRole("button",{name:"Выбрать версию фото latest.png"}),
   {key:"Enter",code:"Enter"});
  fireEvent.click(await screen.findByRole("button",{name:"Просмотреть версию 1 файла old.png"}));
  expect(actions.onViewVersion).toHaveBeenCalledTimes(1);
  expect(actions.onViewVersion).toHaveBeenCalledWith(old);
  expect(onRestoreVersion).not.toHaveBeenCalled();
  expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v2");
 });
 it("opens an older version by clicking its row in read-only mode",async()=>{
  const callbacks=handlers();
  render(<TaskPhotoCard slot={makeSlot("ai")} taskStatus="review"
   isCurrentStage={false} canRestoreVersion={false}
   preview={<img src="/photo.png" alt="Превью"/>}
   profiles={new Map()} canReplace={false} canRemove={false} {...callbacks}/>);
  fireEvent.keyDown(screen.getByRole("button",{name:"Просмотреть версии фото latest.png"}),{key:"Enter",code:"Enter"});
  fireEvent.click(await screen.findByRole("menuitem",{
   name:/Версия 1 файла old.png доступна только для просмотра/,
  }));
  expect(callbacks.onViewVersion).toHaveBeenCalledWith(old);
  expect(screen.queryByRole("button",{name:/Выбрать версию фото/})).not.toBeInTheDocument();
 });
 it("does not allow selecting purged versions",async()=>{
  const actions=handlers(),onRestoreVersion=vi.fn(async()=>{});
  render(<TaskPhotoCard slot={{...makeSlot("design"),
   versions:[{...old,file_purged_at:"2026-12-03T03:00:00Z"},latest]}}
   taskStatus="design_rework" preview={<img alt="Превью" src="/photo.png"/>}
   profiles={new Map()} canReplace={false} canRemove={false}
   canRestoreVersion onRestoreVersion={onRestoreVersion} {...actions}/>);
  fireEvent.keyDown(screen.getByRole("button",{name:"Выбрать версию фото latest.png"}),
   {key:"Enter",code:"Enter"});
  const items=await screen.findAllByRole("menuitem");
  expect(items[1]).toHaveAttribute("data-disabled");
  expect(items[1]).toHaveTextContent("Файл удалён по сроку хранения");
  fireEvent.click(items[1]!);
  expect(onRestoreVersion).not.toHaveBeenCalled();
 });
 it("keeps historical and approval cards read-only regardless of reviewer status",()=>{
  for(const [kind,status] of [["ai","review"],["design","design_review"]] as const){
   for(const state of ["pending","rejected","approved"] as const){
    const view=render(<TaskPhotoCard slot={makeSlot(kind,state)}
     taskStatus={status} canRestoreVersion
     onRestoreVersion={vi.fn(async()=>{})}
     preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map()}
     canReplace={false} canRemove={false} {...handlers()}/>);
    expect(screen.queryByRole("button",{name:/Выбрать версию фото/})).not.toBeInTheDocument();
    view.unmount();
   }
  }
  for(const [kind,status] of [["ai","rework"],["design","design_rework"]] as const){
   const view=render(<TaskPhotoCard slot={makeSlot(kind)}
    taskStatus={status} canRestoreVersion isCurrentStage={false}
    onRestoreVersion={vi.fn(async()=>{})}
    preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map()}
    canReplace={false} canRemove={false} {...handlers()}/>);
   expect(screen.queryByRole("button",{name:/Выбрать версию фото/})).not.toBeInTheDocument();
   view.unmount();
  }
 });
 it("never selects an approved photo, even during rework",async()=>{
  for(const [kind,status] of [["ai","rework"],["design","design_rework"]] as const){
   const onRestoreVersion=vi.fn(async()=>{}),actions=handlers();
   const view=render(<TaskPhotoCard slot={makeSlot(kind,"approved")}
    taskStatus={status} canRestoreVersion
    onRestoreVersion={onRestoreVersion}
    preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map()}
    canReplace={false} canRemove={false} {...actions}/>);
   expect(screen.queryByRole("button",{name:/Выбрать версию фото/})).not.toBeInTheDocument();
   fireEvent.keyDown(screen.getByRole("button",{name:"Просмотреть версии фото latest.png"}),{key:"Enter",code:"Enter"});
   fireEvent.click(await screen.findByRole("menuitem",{name:/Версия 1 файла old.png доступна только для просмотра/}));
   expect(actions.onViewVersion).toHaveBeenCalledWith(old);
   expect(onRestoreVersion).not.toHaveBeenCalled();
   expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v2");
   view.unmount();
  }
 });
 it("uses the actual task status when a unified stage is labeled review",()=>{
  const actions=handlers();
  const view=render(<TaskPhotoCard slot={makeSlot("ai")} taskStatus="review"
   versionSelectionStatus="rework" canRestoreVersion
   onRestoreVersion={vi.fn(async()=>{})}
   preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map()}
   canReplace={false} canRemove={false} {...actions}/>);
  expect(screen.getByRole("button",{name:"Выбрать версию фото latest.png"})).toBeInTheDocument();
  view.rerender(<TaskPhotoCard slot={makeSlot("ai")} taskStatus="review"
   versionSelectionStatus="review" canRestoreVersion
   onRestoreVersion={vi.fn(async()=>{})}
   preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map()}
   canReplace={false} canRemove={false} {...actions}/>);
  expect(screen.queryByRole("button",{name:/Выбрать версию фото/})).not.toBeInTheDocument();
 });
 it("blocks duplicate selection attempts until the server confirms",async()=>{
  let finish!:()=>void;
  const promise=new Promise<void>(resolve=>{finish=resolve;});
  const onRestoreVersion=vi.fn(()=>promise);
  render(<TaskPhotoCard slot={makeSlot("ai")} taskStatus="rework"
   canRestoreVersion onRestoreVersion={onRestoreVersion}
   preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map()}
   canReplace={false} canRemove={false} {...handlers()}/>);
  fireEvent.keyDown(screen.getByRole("button",{name:"Выбрать версию фото latest.png"}),
   {key:"Enter",code:"Enter"});
  fireEvent.click(await screen.findByRole("menuitem",{name:/Выбрать версию 1/}));
  await waitFor(()=>expect(onRestoreVersion).toHaveBeenCalledOnce());
  expect(screen.getByText("Выбираем версию…")).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Выбрать версию фото old.png"})).toBeDisabled();
  finish();
  await waitFor(()=>expect(screen.queryByText("Выбираем версию…")).not.toBeInTheDocument());
 });
});

describe("Review-only compact badges and legacy reference histories",()=>{
 const handlers={onOpen:vi.fn(),onDownload:vi.fn(),onReplace:vi.fn(),onRemove:vi.fn(),onViewVersion:vi.fn()};
 const show=(kind:AssetSlot["kind"],status:TaskStatus,reviewState:AssetSlot["review_state"]="pending")=>
  render(<TaskPhotoCard slot={{...slot,kind,review_state:reviewState}} taskStatus={status}
   preview={<img src="/photo.png" alt="Превью"/>} profiles={new Map([[editor.id,editor]])}
   canReplace={false} canRemove={false} {...handlers}/>);
 it("positions the small version badge on top-left of the photo",()=>{
  const view=show("ai","in_progress");
  const stack=screen.getByTestId("photo-badge-stack");
  const badge=screen.getByTestId("photo-version-badge");
  expect(stack).toHaveClass("absolute","left-2","top-2","flex-col","items-center");
  expect(badge).toHaveClass("text-[10px]");
  expect(badge).toHaveTextContent("v1");
  expect(view.container.querySelector("button.absolute.right-2.top-2")).toHaveClass("size-6");
  expect(view.container.querySelector("div.my-2\\.5")).not.toBeInTheDocument();
 });
 it("places an icon-only review status below the version badge",()=>{
  for(const [state,label,colorClass] of [
   ["pending","Ожидает","bg-tone-warn"],
   ["approved","Утверждено","bg-tone-success"],
   ["rejected","На доработке","bg-tone-danger"],
  ] as const){
   const view=show("ai","review",state);
   const stack=screen.getByTestId("photo-badge-stack");
   const version=screen.getByTestId("photo-version-badge");
   const badge=screen.getByTestId("photo-review-badge");
   expect(stack).toHaveClass("left-2","top-2","flex-col","items-center","gap-1");
   expect(stack.firstElementChild).toBe(version);
   expect(stack.lastElementChild).toBe(badge);
   expect(badge).toHaveClass("size-5","ring-1",colorClass);
   expect(badge).toHaveAttribute("aria-label",`Статус изображения: ${label}`);
   expect(badge).toHaveAttribute("title",label);
   expect(badge).toHaveTextContent(/^$/);
   expect(badge.querySelector("svg")).toHaveClass("size-3.5");
   expect(badge.querySelector("svg")).toHaveAttribute("stroke-width","2.5");
   view.unmount();
  }
 });
 it("only displays review badges during corresponding approval stages",()=>{
  for(const [kind,status,visible] of [
   ["ai","review",true],["ai","rework",false],["ai","in_progress",false],
   ["design","design_review",true],["design","design_rework",false],
   ["manager_reference","review",false],["stylist_reference","design_review",false],
  ] as const){
   const view=show(kind,status);
   expect(!!screen.queryByTestId("photo-review-badge")).toBe(visible);
   view.unmount();
  }
 });
 it("keeps historical reference versions view-only when several versions exist",async()=>{
  const older={...v,id:"ver-old",version_number:1};
  const newer={...v,id:"ver-new",version_number:2,filename:"latest.png"};
  const restore=vi.fn(async()=>{}),viewVersion=vi.fn();
  render(<TaskPhotoCard slot={{...slot,current:newer,versions:[older,newer],current_version_id:newer.id}}
   taskStatus="stylist" preview={<img src="/photo.png" alt="Превью"/>}
   profiles={new Map([[editor.id,editor]])} canReplace canRemove={false} canRestoreVersion onRestoreVersion={restore} {...handlers} onViewVersion={viewVersion}/>);
  expect(screen.queryByRole("button",{name:/Заменить фотографию/})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:/Выбрать версию фото/})).not.toBeInTheDocument();
  fireEvent.keyDown(screen.getByRole("button",{name:"Просмотреть версии фото latest.png"}),{key:"Enter",code:"Enter"});
  fireEvent.click(await screen.findByRole("menuitem",{name:/Версия 1 файла photo.png доступна только для просмотра/}));
  expect(viewVersion).toHaveBeenCalledWith(older);
  expect(restore).not.toHaveBeenCalled();
  expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v2");
 });
});

describe("Done archive cards reuse live task photo design in read-only mode",()=>{
 it("shows the same compact AI thumbnail, version marker and download, without editing actions",()=>{
  const onOpen=vi.fn(),onDownload=vi.fn();
  const {container}=render(<ArchivePhotoCard photo={{
   id:"version-archive",kind:"ai",path:"archive/photo.webp",filename:"archive.webp",
   version:3,created_at:"2026-11-29T21:00:00Z",
  }} taskId="task-archive" slotNumber={1}
   profiles={new Map([[editor.id,editor]])}
   onOpen={onOpen} onDownload={onDownload}/>);
  const card=container.querySelector("article");
  expect(card).toHaveClass("rounded-2xl");
  expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v3");
  // Unlike the legacy archive card, the standard compact footer omits file metadata.
  expect(screen.queryByText("archive.webp")).not.toBeInTheDocument();
  expect(screen.queryByText(/29 нояб/)).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:/Заменить|Удалить фото|Выбрать версию/})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Просмотреть фото archive.webp"}));
  fireEvent.click(screen.getByRole("button",{name:"Скачать фото archive.webp"}));
  expect(onOpen).toHaveBeenCalledOnce();
  expect(onDownload).toHaveBeenCalledOnce();
 });
 it("marks purged archive revisions inside the V1/V2 menu and blocks opening them",async()=>{
  const onOpen=vi.fn(),onDownload=vi.fn();
  const oldPhoto={
   id:"arch-old",slot_id:"arch-slot",kind:"ai",path:"archive/old.webp",
   filename:"old.webp",version:1,created_at:"2026-11-28T10:00:00Z",
   file_purged_at:"2026-12-05T11:00:00Z",is_current:false,
  };
  const nowPhoto={
   id:"arch-new",slot_id:"arch-slot",kind:"ai",path:"archive/new.webp",
   filename:"new.webp",version:2,created_at:"2026-11-29T11:00:00Z",
   is_current:true,
  };
  render(<ArchivePhotoCard photo={nowPhoto} versions={[oldPhoto,nowPhoto]}
   taskId="task-archive" slotNumber={1} profiles={new Map()}
   onOpen={onOpen} onDownload={onDownload}/>);
  fireEvent.keyDown(screen.getByRole("button",{name:"Просмотреть версии фото new.webp"}),{key:"Enter",code:"Enter"});
  const purged=await screen.findByRole("menuitem",{
   name:"Версия 1 удалена по сроку хранения",
  });
  expect(purged).toHaveAttribute("data-disabled");
  expect(purged).toHaveTextContent("Файл удалён по сроку хранения");
  expect(within(purged).getByRole("note")).toHaveTextContent("Файл удалён по сроку хранения");
  fireEvent.click(purged);
  expect(onOpen).not.toHaveBeenCalled();
  expect(onDownload).not.toHaveBeenCalled();
 });

 it("shows a deleted-file placeholder when an archived current version was purged",()=>{
  const purged={
   id:"arch-old-current",slot_id:"arch-slot",kind:"ai",path:"archive/old.webp",
   filename:"old.webp",version:1,created_at:"2026-11-28T10:00:00Z",
   file_purged_at:"2026-12-05T11:00:00Z",is_current:true,
  };
  const onOpen=vi.fn(),onDownload=vi.fn();
  render(<ArchivePhotoCard photo={purged} taskId="task-archive" slotNumber={1}
   profiles={new Map()} onOpen={onOpen} onDownload={onDownload}/>);
  expect(screen.getByRole("note")).toHaveTextContent("Файл удалён по сроку хранения");
  const open=screen.getByRole("button",{name:"Просмотреть фото old.webp"});
  const download=screen.getByRole("button",{name:"Скачать фото old.webp"});
  expect(open).toBeDisabled();
  expect(download).toBeDisabled();
  fireEvent.click(open);
  fireEvent.click(download);
  expect(onOpen).not.toHaveBeenCalled();
  expect(onDownload).not.toHaveBeenCalled();
 });

 it("keeps the purged warning for completed and cancelled live task galleries",async()=>{
  for(const status of ["completed","cancelled"] as const){
   const old={...v,id:"old",version_number:1,filename:"old.png",
    file_purged_at:"2026-12-08T10:00:00Z"};
   const newer={...v,id:"new",version_number:2,filename:"new.png"};
   const actions={onOpen:vi.fn(),onDownload:vi.fn(),onReplace:vi.fn(),
    onRemove:vi.fn(),onViewVersion:vi.fn()};
   const view=render(<TaskPhotoCard slot={{...slot,kind:"ai",current:newer,
     current_version_id:newer.id,versions:[old,newer]}}
    taskStatus={status} preview={<img alt="Превью" src="/new.png"/>}
    profiles={new Map()} canReplace={false} canRemove={false} {...actions}/>);
   fireEvent.keyDown(screen.getByRole("button",{name:"Просмотреть версии фото new.png"}),{key:"Enter",code:"Enter"});
   const row=await screen.findByRole("menuitem",{name:"Версия 1 удалена по сроку хранения"});
   expect(row).toHaveAttribute("data-disabled");
   expect(within(row).getByRole("note")).toHaveTextContent("Файл удалён по сроку хранения");
   view.unmount();
  }
 });

 it("keeps a stylist reference in the standard gallery style without a version badge",()=>{
  render(<ArchivePhotoCard photo={{
   id:"archive-stylist",kind:"stylist_reference",path:"archive/stylist.jpg",
   filename:"stylist.jpg",version:1,created_at:"2026-11-29T21:00:00Z",
  }} taskId="task-archive" slotNumber={1} profiles={new Map()}
   onOpen={vi.fn()} onDownload={vi.fn()}/>);
  expect(screen.getByRole("button",{name:"Просмотреть фото stylist.jpg"})).toBeInTheDocument();
  expect(screen.queryByTestId("photo-version-badge")).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:/Заменить|Удалить фото/})).not.toBeInTheDocument();
 });
});
