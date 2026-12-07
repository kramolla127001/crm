// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { FileDropzone, PendingPhotoCard, PHOTO_TILE_GRID_CLASS, type UploadItem } from "@/components/tasks/upload";
import { canCollapseMaterialGallery } from "@/lib/material-gallery";

afterEach(cleanup);

describe("Photo gallery upload and clipboard", () => {
  it("uses one dashed area for selection and hides the hint when photos appear", () => {
    const onFiles = vi.fn();
    const { rerender } = render(<FileDropzone galleryTitle="Референсы стилиста" galleryCount={0} onFiles={onFiles} />);
    const zone = screen.getByRole("group", { name: "Зона фотографий: Референсы стилиста" });
    expect(screen.getByText("Нажмите или перетащите фотографии сюда")).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Добавить фото" })).not.toBeInTheDocument();
    expect(zone).toHaveClass("border-dashed");

    const image = new File(["data"], "photo.png", { type: "image/png" });
    fireEvent.change(screen.getByLabelText("Выбрать файлы для загрузки"), { target: { files: [image] } });
    expect(onFiles).toHaveBeenCalledWith([image]);
    rerender(<FileDropzone galleryTitle="Референсы стилиста" galleryCount={1} onFiles={onFiles}><p>Миниатюра</p></FileDropzone>);
    expect(screen.getByText("Миниатюра")).toBeInTheDocument();
    expect(screen.queryByText("Нажмите или перетащите фотографии сюда")).not.toBeInTheDocument();
    expect(screen.queryByText("Можно вставить изображение через Ctrl+V")).not.toBeInTheDocument();
  });

  it("opens the computer file picker by clicking free gallery space, without a separate button", () => {
    const onFiles = vi.fn();
    // The task modal uses a native <details> around all photo galleries.
    // The picker must not mistake this ancestor for a nested interactive control.
    render(
      <details open>
        <summary>Фотографии и загрузка</summary>
        <FileDropzone galleryTitle="Референсы стилиста" galleryCount={2} onFiles={onFiles}>
          <div data-testid="photo-grid">
            <article>
              <p>Карточка фотографии</p>
              <button type="button">Просмотреть фото</button>
              <details open>
                <summary>История фотографии</summary>
                <p>Версия 1</p>
              </details>
            </article>
          </div>
        </FileDropzone>
      </details>,
    );
    const input = screen.getByLabelText("Выбрать файлы для загрузки") as HTMLInputElement;
    const zone = screen.getByRole("group", { name: "Зона фотографий: Референсы стилиста" });
    expect(input).toHaveClass("sr-only");
    expect(screen.queryByRole("button", { name: /Добавить фото/ })).not.toBeInTheDocument();
    const clickPicker = vi.spyOn(input, "click").mockImplementation(() => {});

    fireEvent.click(zone);
    fireEvent.click(screen.getByTestId("photo-grid")); // Empty space around the cards
    expect(clickPicker).toHaveBeenCalledTimes(2);

    fireEvent.keyDown(zone, { key: "Enter" });
    expect(clickPicker).toHaveBeenCalledTimes(3);

    fireEvent.click(screen.getByText("Карточка фотографии"));
    fireEvent.click(screen.getByRole("button", { name: "Просмотреть фото" }));
    fireEvent.click(screen.getByText("Версия 1")); // Nested history must stay interactive
    fireEvent.click(screen.getByRole("button", { name: "Свернуть Референсы стилиста" }));
    expect(clickPicker).toHaveBeenCalledTimes(3);

    fireEvent.click(zone); // A collapsed gallery must not open the picker
    expect(clickPicker).toHaveBeenCalledTimes(3);
  });

  it("requires a pointer gesture from within the gallery before opening a file chooser", () => {
    render(<FileDropzone galleryTitle="Креатор" galleryCount={1} onFiles={vi.fn()}>
      <article>Сохранённая фотография</article>
    </FileDropzone>);
    const input = screen.getByLabelText("Выбрать файлы для загрузки") as HTMLInputElement;
    const openPicker = vi.spyOn(input, "click").mockImplementation(() => {});
    const zone = screen.getByRole("group", { name: "Зона фотографий: Креатор" });

    // A portalled version-menu item has no pointerdown inside the gallery.
    // After its menu closes the browser may send a click to the bare zone.
    fireEvent.click(zone, { detail: 1 });
    expect(openPicker).not.toHaveBeenCalled();

    // Even if the dropdown trigger had suppressed its own click, a pointer
    // gesture on its portalled menu must clear the old gallery pointer origin.
    fireEvent.pointerDown(zone);
    fireEvent.pointerDown(document.body);
    fireEvent.click(zone, { detail: 1 });
    expect(openPicker).not.toHaveBeenCalled();

    // Starting on a nested photo cannot authorize a retargeted free-space click.
    fireEvent.pointerDown(screen.getByText("Сохранённая фотография"));
    fireEvent.click(zone, { detail: 1 });
    expect(openPicker).not.toHaveBeenCalled();

    // Ordinary mouse/touch interaction with the zone still opens the picker.
    fireEvent.pointerDown(zone);
    fireEvent.click(zone, { detail: 1 });
    expect(openPicker).toHaveBeenCalledTimes(1);

    // Each real pointer gesture authorizes only its own click.
    fireEvent.click(zone, { detail: 1 });
    expect(openPicker).toHaveBeenCalledTimes(1);
  });

  it("toggles when the gallery title is clicked and highlights the title like the chevron", () => {
    const onFiles = vi.fn();
    render(<FileDropzone galleryTitle="Референсы менеджера" galleryCount={1} onFiles={onFiles}>
      <p>Сохранённое фото</p>
    </FileDropzone>);
    const title = screen.getByText("Референсы менеджера");
    const toggle = screen.getByRole("button", { name: "Свернуть Референсы менеджера" });
    expect(toggle).toContainElement(title);
    expect(toggle).toHaveClass("hover:text-primary");

    fireEvent.click(title);
    expect(screen.getByRole("button", { name: "Развернуть Референсы менеджера" }))
      .toHaveAttribute("aria-expanded", "false");
    expect(screen.getByText("Сохранённое фото")).not.toBeVisible();

    fireEvent.click(title);
    expect(screen.getByRole("button", { name: "Свернуть Референсы менеджера" }))
      .toHaveAttribute("aria-expanded", "true");
    expect(screen.getByText("Сохранённое фото")).toBeVisible();
    expect(onFiles).not.toHaveBeenCalled();
  });

  it("collapses and expands only the selected photo area while retaining its images", () => {
    const onFiles = vi.fn();
    render(<FileDropzone galleryTitle="Референсы менеджера" galleryCount={2} onFiles={onFiles}>
      <p>Сохранённое фото</p>
    </FileDropzone>);
    const collapse = screen.getByRole("button", { name: "Свернуть Референсы менеджера" });
    expect(collapse).toHaveAttribute("aria-expanded", "true");
    fireEvent.click(collapse);
    const expand = screen.getByRole("button", { name: "Развернуть Референсы менеджера" });
    expect(expand).toHaveAttribute("aria-expanded", "false");
    expect(screen.getByText("Сохранённое фото")).not.toBeVisible();
    fireEvent.click(expand);
    expect(screen.getByText("Сохранённое фото")).toBeVisible();
    expect(screen.getByLabelText("Фотографий: 2")).toBeInTheDocument();
  });

  it("renders the AI approval button in the gallery header independently of collapse and upload", () => {
    const onFiles = vi.fn(), onDecision = vi.fn();
    render(<FileDropzone galleryTitle="AI-изображения" galleryCount={2} disabled hideTrigger
      galleryAction={<button type="button" onClick={onDecision}>Утвердить</button>}
      onFiles={onFiles}>
      <p>Два фото</p>
    </FileDropzone>);
    const collapse=screen.getByRole("button",{name:"Свернуть AI-изображения"});
    const decision=screen.getByRole("button",{name:"Утвердить"});
    expect(collapse).toHaveAttribute("aria-expanded","true");
    expect(collapse.contains(decision)).toBe(false); // Not a nested button.
    fireEvent.click(decision);
    expect(onDecision).toHaveBeenCalledTimes(1);
    expect(collapse).toHaveAttribute("aria-expanded","true");
    expect(onFiles).not.toHaveBeenCalled();
    fireEvent.click(collapse);
    expect(screen.getByRole("button",{name:"Развернуть AI-изображения"})).toHaveAttribute("aria-expanded","false");
    expect(decision).toBeInTheDocument(); // Still available from the header.
    expect(screen.getByText("Два фото")).not.toBeVisible();
  });

  it("does not paste an image into a collapsed gallery", () => {
    const onFiles = vi.fn();
    render(<FileDropzone galleryTitle="AI-изображения" galleryCount={1} onFiles={onFiles} />);
    fireEvent.click(screen.getByRole("button", { name: "Свернуть AI-изображения" }));
    const image = new File(["image"], "image.png", { type: "image/png" });
    fireEvent.paste(window, { clipboardData: { items: [{ kind: "file", type: "image/png", getAsFile: () => image }] } });
    expect(onFiles).not.toHaveBeenCalled();
  });

  it("accepts drag and drop inside the gallery", () => {
    const onFiles = vi.fn();
    render(<FileDropzone galleryTitle="Референсы менеджера" galleryCount={0} onFiles={onFiles} />);
    const image = new File(["data"], "reference.jpg", { type: "image/jpeg" });
    fireEvent.drop(screen.getByRole("group", { name: "Зона фотографий: Референсы менеджера" }), { dataTransfer: { files: [image] } });
    expect(onFiles).toHaveBeenCalledWith([image]);
  });

  it("restores Ctrl+V without duplicate uploads", () => {
    const onFiles = vi.fn();
    render(<FileDropzone galleryTitle="Референсы менеджера" galleryRequired onFiles={onFiles} />);
    const image = new File(["data"], "image.png", { type: "image/png" });
    fireEvent.paste(window, { clipboardData: { items: [{ kind: "file", type: "image/png", getAsFile: () => image }] } });
    expect(onFiles).toHaveBeenCalledTimes(1);
    const pastedFiles = onFiles.mock.calls[0]?.[0] as File[] | undefined;
    expect(pastedFiles).toHaveLength(1);
    expect(pastedFiles?.[0]?.type).toBe("image/png");
  });

  it("sends Ctrl+V only to the currently selected photo gallery", () => {
    const first = vi.fn(), second = vi.fn();
    render(<>
      <FileDropzone galleryTitle="Фото AI" galleryCount={0} onFiles={first} />
      <FileDropzone galleryTitle="Референсы стилиста" galleryCount={0} onFiles={second} />
    </>);
    fireEvent.pointerDown(screen.getByRole("group", { name: "Зона фотографий: Референсы стилиста" }));
    const image = new File(["data"], "picture.png", { type: "image/png" });
    fireEvent.paste(window, { clipboardData: { items: [{ kind: "file", type: "image/png", getAsFile: () => image }] } });
    expect(second).toHaveBeenCalledTimes(1);
    expect(first).not.toHaveBeenCalled();
  });

  it("does not submit a replacement drop to its parent gallery", () => {
    const parent = vi.fn(), replace = vi.fn();
    render(<FileDropzone galleryTitle="Референсы менеджера" galleryCount={1} onFiles={parent}>
      <FileDropzone iconOnly onFiles={replace} />
    </FileDropzone>);
    const image = new File(["data"], "replacement.png", { type: "image/png" });
    fireEvent.drop(screen.getByRole("button", { name: "Заменить фотографию" }).parentElement!, { dataTransfer: { files: [image] } });
    expect(replace).toHaveBeenCalledWith([image]);
    expect(parent).not.toHaveBeenCalled();
  });

  it("never uploads images into a read-only gallery", () => {
    const onFiles = vi.fn();
    render(<FileDropzone galleryTitle="Фото AI" galleryCount={0} disabled hideTrigger onFiles={onFiles} />);
    const zone = screen.getByRole("group", { name: "Зона фотографий: Фото AI" });
    const image = new File(["data"], "reference.jpg", { type: "image/jpeg" });
    fireEvent.drop(zone, { dataTransfer: { files: [image] } });
    fireEvent.paste(window, { clipboardData: { items: [{ kind: "file", type: "image/jpeg", getAsFile: () => image }] } });
    expect(onFiles).not.toHaveBeenCalled();
  });
});

describe("Inline photo upload progress", () => {
  const makeItem = (stage: UploadItem["stage"], progress: number): UploadItem => ({
    id: "upload-1", kind: "manager_reference",
    file: new File(["data"], "new-photo.png", { type: "image/png" }),
    name: "new-photo.png", size: 4, stage, progress, preview: "blob:photo-preview",
  });

  it("uses auto-fill columns without stretching sibling cards when one history is expanded", () => {
    expect(PHOTO_TILE_GRID_CLASS).toContain("auto-fill");
    expect(PHOTO_TILE_GRID_CLASS).toContain("minmax");
    // CSS Grid defaults to align-items: stretch, making every card in the row
    // as tall as the one whose history details were expanded.
    expect(PHOTO_TILE_GRID_CLASS).toContain("items-start");
  });

  it("shows a pending image thumbnail with its actual upload progress", () => {
    render(<PendingPhotoCard item={makeItem("upload", 42)} />);
    expect(screen.getByRole("img", { name: "new-photo.png" })).toHaveAttribute("src", "blob:photo-preview");
    expect(screen.getByText("Загрузка 42%")).toBeInTheDocument();
    expect(screen.getByRole("progressbar", { name: "Загрузка new-photo.png" })).toHaveAttribute("aria-valuenow", "42");
  });

  it("keeps the saved-card layout, disables normal controls and allows upload cancellation", () => {
    const cancel = vi.fn();
    const { container } = render(<PendingPhotoCard item={makeItem("upload", 42)} onCancel={cancel}/>);
    const card = container.querySelector('[data-upload-stage="upload"]');
    expect(card).not.toBeNull();
    expect(card?.querySelector('[class*="aspect-[3/2]"]')).not.toBeNull();
    expect(screen.getByRole("button", { name: "Просмотреть фото new-photo.png" })).toBeDisabled();
    expect(screen.queryByText("new-photo.png")).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Скачать фото new-photo.png" })).toBeDisabled();
    const cancelButton = screen.getByRole("button", { name: "Отменить загрузку new-photo.png" });
    expect(cancelButton).toBeEnabled();
    fireEvent.click(cancelButton);
    expect(cancel).toHaveBeenCalledWith("upload-1");
    expect(screen.queryByRole("button", { name: "Удалить фото new-photo.png" })).not.toBeInTheDocument();
  });

  it("prevents cancelling once version registration is in progress", () => {
    const cancel = vi.fn();
    render(<PendingPhotoCard item={makeItem("register", 100)} onCancel={cancel}/>);
    const button = screen.getByRole("button", { name: "Отменить загрузку new-photo.png" });
    expect(button).toBeDisabled();
    fireEvent.click(button);
    expect(cancel).not.toHaveBeenCalled();
  });

  it("keeps progress on the replacement thumbnail even before a slot has a registered version", () => {
    const item={...makeItem("upload",78),id:"replace-unregistered",replacingSlotId:"slot-unregistered"};
    const {container}=render(<PendingPhotoCard item={item}/>);
    const thumbnail=container.querySelector('[data-upload-stage="upload"]');
    expect(thumbnail).not.toBeNull();
    expect(thumbnail).toContainElement(screen.getByRole("img",{name:"new-photo.png"}));
    expect(thumbnail).toContainElement(screen.getByRole("progressbar",{name:"Загрузка new-photo.png"}));
    expect(screen.getByText("Загрузка 78%")).toBeInTheDocument();
    expect(container.querySelector("ul")).toBeNull();
  });

  it("shows registration progress or an error in the same placeholder", () => {
    const { rerender } = render(<PendingPhotoCard item={makeItem("register", 100)} />);
    expect(screen.getByText("Регистрируем версию…")).toBeInTheDocument();
    rerender(<PendingPhotoCard item={{ ...makeItem("error", 25), error: "Файл не загрузился" }} />);
    expect(screen.getByText("Файл не загрузился")).toBeInTheDocument();
  });
});

describe("Task stage with multiple photo types", () => {
 it("allows collapsing manager references and the AI upload gallery independently", () => {
  const onFiles=vi.fn();
  render(<>
   <FileDropzone galleryTitle="Референсы менеджера" galleryCount={1}
    galleryCollapsible={canCollapseMaterialGallery("manager_reference",2)}
    onFiles={onFiles}><p>Референс менеджера</p></FileDropzone>
   <FileDropzone galleryTitle="AI-изображения" galleryCount={0}
    galleryCollapsible={canCollapseMaterialGallery("ai",2)}
    onFiles={onFiles} />
  </>);
  // Controlled manager expansion is tested via the explicit gallery callback.
  expect(screen.getByRole("button",{name:"Свернуть Референсы менеджера"})).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Свернуть AI-изображения"})).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Свернуть AI-изображения"}));
  expect(screen.getByRole("button",{name:"Развернуть AI-изображения"})).toBeInTheDocument();
  expect(screen.getByText("Референс менеджера")).toBeVisible();
  fireEvent.click(screen.getByRole("button",{name:"Свернуть Референсы менеджера"}));
  expect(screen.getByRole("button",{name:"Развернуть Референсы менеджера"})).toBeInTheDocument();
  expect(screen.getByText("Референс менеджера")).not.toBeVisible();
  fireEvent.click(screen.getByRole("button",{name:"Развернуть Референсы менеджера"}));
  expect(screen.getByText("Референс менеджера")).toBeVisible();
  expect(screen.getByRole("button",{name:"Развернуть AI-изображения"})).toBeInTheDocument();
 });
 it("preserves the fixed manager reference gallery when it is the only type", () => {
  render(<FileDropzone galleryTitle="Референсы менеджера" galleryCount={1}
   galleryCollapsible={canCollapseMaterialGallery("manager_reference",1)}
   onFiles={vi.fn()}><p>Референс менеджера</p></FileDropzone>);
  expect(screen.queryByRole("button",{name:"Свернуть Референсы менеджера"})).not.toBeInTheDocument();
  expect(screen.getByText("Референс менеджера")).toBeVisible();
 });
});
