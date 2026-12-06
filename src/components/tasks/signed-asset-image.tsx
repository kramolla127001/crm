import { useCallback, useEffect, useRef, useState } from "react";
import { Image as ImageIcon } from "lucide-react";
import { signedUrl } from "@/lib/api";

const MAX_RETRIES = 2; // In addition to the initial request.
const RETRY_DELAY_MS = 500;
const NEAR_VIEWPORT_MARGIN = "250px";

/**
 * Private Storage thumbnail. Request a short-lived signed URL only when the
 * image is about to enter the viewport (including nested modal scrollers).
 * If the URL request or image download fails, get a NEW URL, at most twice.
 *
 * No global URL cache: cached 120-second tokens become invalid while a modal
 * sits open. Every mount/retry has its own permission-checked request.
 */
export function SignedAssetImage({
  path, alt, className, placeholderClassName,
}: {
  path: string;
  alt: string;
  className?: string;
  placeholderClassName?: string;
}) {
  const elementRef = useRef<HTMLSpanElement>(null);
  const timeoutRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const pathRef = useRef(path);
  pathRef.current = path;
  const [nearPath, setNearPath] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);
  const [image, setImage] = useState<{ path: string; url: string } | null>(null);
  const [failed, setFailed] = useState(false);

  const retry = useCallback(() => {
    if (timeoutRef.current) return; // Only one pending retry per failure.
    setImage(null);
    if (attempt >= MAX_RETRIES) {
      setFailed(true);
      return;
    }
    timeoutRef.current = setTimeout(() => {
      timeoutRef.current = null;
      setAttempt(attempt + 1);
    }, RETRY_DELAY_MS * (attempt + 1));
  }, [attempt]);

  const retryManually = () => {
    if (timeoutRef.current) clearTimeout(timeoutRef.current);
    timeoutRef.current = null;
    setImage(null);
    setAttempt(0);
    setFailed(false);
  };

  useEffect(() => {
    // The DOM node remains the same while the slot receives a new version.
    // Reset its retries and stop any in-flight work for the previous path.
    setNearPath(null);
    setAttempt(0);
    setImage(null);
    setFailed(false);
    if (timeoutRef.current) clearTimeout(timeoutRef.current);
    timeoutRef.current = null;

    const element = elementRef.current;
    if (!element || !path) return;
    if (typeof IntersectionObserver === "undefined") {
      setNearPath(path); // Older browsers: render instead of permanently blank.
      return;
    }
    const observer = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.isIntersecting)) {
        setNearPath(path);
        observer.disconnect();
      }
    }, { rootMargin: NEAR_VIEWPORT_MARGIN });
    observer.observe(element);
    return () => observer.disconnect();
  }, [path]);

  useEffect(() => {
    if (nearPath !== path || !path || failed) return;
    let cancelled = false;
    void signedUrl(path).then(url => {
      if (!cancelled && pathRef.current === path) setImage({ path, url });
    }).catch(() => {
      if (!cancelled && pathRef.current === path) retry();
    });
    return () => { cancelled = true; };
  }, [path, nearPath, attempt, failed, retry]);

  useEffect(() => () => {
    if (timeoutRef.current) clearTimeout(timeoutRef.current);
  }, []);

  const url = image?.path === path ? image.url : null;
  return <span ref={elementRef}
    className="flex h-full w-full items-center justify-center"
    data-image-state={failed ? "failed" : url ? "ready" : nearPath === path ? "loading" : "deferred"}>
    {failed ? (
      <span className="flex flex-col items-center justify-center gap-1 px-2 text-center text-xs text-muted-foreground">
        <span role="status" aria-label="Ошибка загрузки фотографии">Ошибка загрузки фотографии</span>
        <button type="button" onClick={retryManually}
          aria-label="Повторить загрузку фотографии"
          className="rounded px-1.5 py-0.5 text-primary underline-offset-2 hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
          Повторить
        </button>
      </span>
    ) : url ? (
      <img key={url} src={url} alt={alt} loading="eager"
        className={className}
        onError={() => { if (pathRef.current === path) retry(); }}/>
    ) : (
      <ImageIcon aria-hidden="true" className={placeholderClassName ?? "size-6 text-muted-foreground"}/>
    )}
  </span>;
}
