// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { SignedAssetImage } from "@/components/tasks/signed-asset-image";

const sign=vi.hoisted(()=>vi.fn());
vi.mock("@/lib/api",()=>({signedUrl:sign}));

let enterViewport:()=>void=()=>{};
class MockIntersectionObserver {
  constructor(cb:IntersectionObserverCallback) {
    enterViewport=()=>cb([{isIntersecting:true} as IntersectionObserverEntry],
      this as unknown as IntersectionObserver);
  }
  observe=vi.fn();
  disconnect=vi.fn();
  unobserve=vi.fn();
}

beforeEach(()=>{
  sign.mockReset().mockResolvedValue("signed-url-1");
  vi.stubGlobal("IntersectionObserver", MockIntersectionObserver);
});
afterEach(()=>{
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe("Private signed image thumbnails",()=>{
  it("waits until the image nears the viewport before requesting a 120-second link",async()=>{
    render(<SignedAssetImage path="task/slot/image.jpg" alt="Фото товара" />);
    expect(sign).not.toHaveBeenCalled();
    expect(screen.queryByRole("img",{name:"Фото товара"})).not.toBeInTheDocument();

    await act(async()=>{enterViewport(); await Promise.resolve()});
    expect(sign).toHaveBeenCalledExactlyOnceWith("task/slot/image.jpg");
    expect(screen.getByRole("img",{name:"Фото товара"})).toHaveAttribute("src","signed-url-1");
    expect(screen.getByRole("img",{name:"Фото товара"})).toHaveAttribute("loading","eager");
  });

  it("renews an expired signed URL after image error but stops after two retries",async()=>{
    sign.mockReset()
      .mockResolvedValueOnce("signed-url-1")
      .mockResolvedValueOnce("signed-url-2")
      .mockResolvedValueOnce("signed-url-3");
    render(<SignedAssetImage path="task/slot/image.jpg" alt="Фото товара" />);
    await act(async()=>{enterViewport(); await Promise.resolve()});
    expect(screen.getByRole("img",{name:"Фото товара"})).toHaveAttribute("src","signed-url-1");

    vi.useFakeTimers();
    fireEvent.error(screen.getByRole("img",{name:"Фото товара"}));
    expect(screen.queryByRole("img",{name:"Фото товара"})).not.toBeInTheDocument();
    await act(async()=>{vi.advanceTimersByTime(500);await Promise.resolve()});
    expect(screen.getByRole("img",{name:"Фото товара"})).toHaveAttribute("src","signed-url-2");

    fireEvent.error(screen.getByRole("img",{name:"Фото товара"}));
    await act(async()=>{vi.advanceTimersByTime(1000);await Promise.resolve()});
    expect(screen.getByRole("img",{name:"Фото товара"})).toHaveAttribute("src","signed-url-3");

    fireEvent.error(screen.getByRole("img",{name:"Фото товара"}));
    await act(async()=>{vi.advanceTimersByTime(5000);await Promise.resolve()});
    expect(sign).toHaveBeenCalledTimes(3);
    expect(screen.queryByRole("img",{name:"Фото товара"})).not.toBeInTheDocument();
  });

  it("retries signed URL generation failures, not only failed image downloads",async()=>{
    sign.mockReset().mockRejectedValueOnce(new Error("Temporary network error"))
      .mockResolvedValueOnce("fresh-url");
    vi.useFakeTimers();
    render(<SignedAssetImage path="task/slot/image.jpg" alt="Фото товара" />);
    await act(async()=>{enterViewport();await Promise.resolve()});
    expect(sign).toHaveBeenCalledTimes(1);
    await act(async()=>{vi.advanceTimersByTime(500);await Promise.resolve()});
    expect(sign).toHaveBeenCalledTimes(2);
    expect(screen.getByRole("img",{name:"Фото товара"})).toHaveAttribute("src","fresh-url");
  });

  it("shows a retry button after repeated failures and can recover manually",async()=>{
    sign.mockReset().mockRejectedValue(new Error("Temporary network failure"));
    vi.useFakeTimers();
    render(<SignedAssetImage path="task/slot/image.jpg" alt="Фото товара" />);
    await act(async()=>{enterViewport();await Promise.resolve()});
    await act(async()=>{vi.advanceTimersByTime(500);await Promise.resolve()});
    await act(async()=>{vi.advanceTimersByTime(1000);await Promise.resolve()});
    expect(sign).toHaveBeenCalledTimes(3);
    const retry=screen.getByRole("button",{name:"Повторить загрузку фотографии"});
    expect(screen.getByRole("status",{name:"Ошибка загрузки фотографии"})).toBeInTheDocument();
    sign.mockReset().mockResolvedValue("recovered-signed-url");
    await act(async()=>{fireEvent.click(retry);await Promise.resolve()});
    expect(sign).toHaveBeenCalledOnce();
    expect(screen.getByRole("img",{name:"Фото товара"})).toHaveAttribute("src","recovered-signed-url");
  });

  it("keeps the photo card visible when the source file no longer exists",async()=>{
    sign.mockReset().mockRejectedValue(new Error("Object not found"));
    vi.useFakeTimers();
    const {container}=render(<article data-testid="photo-card">
      <SignedAssetImage path="task/slot/library-pointer.png" alt="Фото из библиотеки" />
    </article>);
    await act(async()=>{enterViewport();await Promise.resolve()});
    await act(async()=>{vi.advanceTimersByTime(500);await Promise.resolve()});
    await act(async()=>{vi.advanceTimersByTime(1000);await Promise.resolve()});
    expect(screen.getByTestId("photo-card")).toBeInTheDocument();
    expect(screen.getByRole("status",{name:"Ошибка загрузки фотографии"})).toBeInTheDocument();
    expect(container.querySelector("img")).toBeNull();
  });

  it("requests a new URL when the current image is replaced by a new version",async()=>{
    sign.mockReset().mockResolvedValueOnce("version-one").mockResolvedValueOnce("version-two");
    const {rerender}=render(<SignedAssetImage path="task/slot/v1.jpg" alt="Версия" />);
    await act(async()=>{enterViewport();await Promise.resolve()});
    expect(screen.getByRole("img",{name:"Версия"})).toHaveAttribute("src","version-one");
    rerender(<SignedAssetImage path="task/slot/v2.jpg" alt="Версия" />);
    await act(async()=>{enterViewport();await Promise.resolve()});
    expect(sign).toHaveBeenNthCalledWith(2,"task/slot/v2.jpg");
    expect(screen.getByRole("img",{name:"Версия"})).toHaveAttribute("src","version-two");
  });

  it("renders immediately on older browsers without IntersectionObserver",async()=>{
    vi.stubGlobal("IntersectionObserver",undefined);
    render(<SignedAssetImage path="task/slot/image.jpg" alt="Фото товара" />);
    await act(async()=>{await Promise.resolve()});
    expect(sign).toHaveBeenCalledOnce();
  });
});
