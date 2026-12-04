// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { useState } from "react";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { ImageLightbox } from "@/components/image-lightbox";

afterEach(cleanup);

describe("ImageLightbox", () => {
  it("opens in a modal and rotates without modifying the source image", () => {
    const close = vi.fn();
    render(<ImageLightbox url="/photo.png" name="Фото.png" onClose={close} />);
    expect(screen.getByRole("dialog", { name: "Просмотр изображения" })).toBeInTheDocument();
    const photo = screen.getByRole("img", { name: "Фото.png" });
    expect(photo).toHaveAttribute("src", "/photo.png");
    fireEvent.click(screen.getByRole("button", { name: "Повернуть вправо" }));
    expect(photo).toHaveStyle({ transform: "translate(-50%, -50%) rotate(90deg)" });
    fireEvent.click(screen.getByRole("button", { name: "Повернуть влево" }));
    expect(photo).toHaveStyle({ transform: "translate(-50%, -50%) rotate(0deg)" });
    fireEvent.click(screen.getByRole("button", { name: "Закрыть просмотр" }));
    expect(close).toHaveBeenCalledOnce();
  });

  it("resets rotation when another photo is selected", () => {
    const close = vi.fn();
    const { rerender } = render(<ImageLightbox url="/first.png" onClose={close} />);
    fireEvent.click(screen.getByRole("button", { name: "Повернуть вправо" }));
    rerender(<ImageLightbox url="/second.png" onClose={close} />);
    expect(screen.getByRole("img", { name: "Фотография" })).toHaveStyle({
      transform: "translate(-50%, -50%) rotate(0deg)",
    });
  });
  it("moves between photos in one gallery with buttons, keyboard and reset rotation", () => {
    const photos = ["/first.png", "/second.png", "/third.png"];
    function Gallery(){
      const [index,setIndex]=useState(0);
      return <ImageLightbox url={photos[index]!} name={`photo-${index}.png`} onClose={vi.fn()}
        total={photos.length} position={index}
        onPrevious={()=>setIndex(i=>Math.max(0,i-1))}
        onNext={()=>setIndex(i=>Math.min(photos.length-1,i+1))}/>;
    }
    render(<Gallery/>);
    expect(screen.getByText("Фото 1 из 3")).toBeInTheDocument();
    const previous=screen.getByRole("button",{name:"Предыдущая фотография"});
    const next=screen.getByRole("button",{name:"Следующая фотография"});
    expect(previous).toBeDisabled();
    expect(previous).toHaveClass("absolute","left-2","top-1/2");
    expect(next).toHaveClass("absolute","right-2","top-1/2");
    expect(previous.querySelector("svg")).toBeInTheDocument();
    expect(next.querySelector("svg")).toBeInTheDocument();
    expect(screen.queryByRole("button",{name:"Предыдущая"})).not.toBeInTheDocument();
    expect(screen.queryByRole("button",{name:"Следующая"})).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("button",{name:"Повернуть вправо"}));
    fireEvent.click(next);
    expect(screen.getByRole("img",{name:"photo-1.png"})).toHaveAttribute("src","/second.png");
    expect(screen.getByRole("img",{name:"photo-1.png"})).toHaveStyle({
      transform:"translate(-50%, -50%) rotate(0deg)",
    });
    fireEvent.keyDown(screen.getByRole("dialog"),{key:"ArrowRight"});
    expect(screen.getByText("Фото 3 из 3")).toBeInTheDocument();
    expect(next).toBeDisabled();
    fireEvent.keyDown(screen.getByRole("dialog"),{key:"ArrowLeft"});
    expect(screen.getByText("Фото 2 из 3")).toBeInTheDocument();
  });

  it("keeps navigation and rotation controls but not card actions", () => {
    render(<ImageLightbox url="/photo.png" onClose={vi.fn()}/>);
    expect(screen.getByRole("button",{name:"Повернуть влево"})).toBeInTheDocument();
    expect(screen.getByRole("button",{name:"Повернуть вправо"})).toBeInTheDocument();
    expect(screen.queryByRole("button",{name:"Скачать"})).not.toBeInTheDocument();
    expect(screen.queryByRole("button",{name:"Заменить"})).not.toBeInTheDocument();
    expect(screen.queryByRole("button",{name:"Удалить"})).not.toBeInTheDocument();
  });

});
