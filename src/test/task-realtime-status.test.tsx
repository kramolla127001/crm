// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider, useQuery } from "@tanstack/react-query";
import { useRealtimeInvalidate, CRM_TASK_LIST_REALTIME_TOPIC } from "@/hooks/use-data";
import { qk } from "@/lib/api";

const live = vi.hoisted(() => ({
  onMessage: null as null | (() => void),
  onConnection: null as null | ((status: string) => void),
  topic: "",
  channelPrivate: true,
  removeChannel: vi.fn(async () => "ok"),
}));

vi.mock("@supabase/supabase-js", () => ({
  createClient: () => {
    const channel = {
      on(_type: string, _event: { event: string }, callback: () => void) {
        live.onMessage = callback;
        return channel;
      },
      subscribe(callback: (status: string) => void) {
        live.onConnection = callback;
        return channel;
      },
    };
    return {
      channel(name: string, options: { config: { private: boolean } }) {
        live.topic = name;
        live.channelPrivate = options.config.private;
        return channel;
      },
      removeChannel: live.removeChannel,
    };
  },
}));

function Probe() {
  useRealtimeInvalidate("tasks-board", "tasks", [qk.tasks]);
  return null;
}


// Simulates the creator's still-open gallery with a server-backed photo list.
// A manager's remove + upload must invalidate this active query across sessions.
function CreatorGalleryProbe({ readSlots }: { readSlots: () => Promise<string[]> }) {
  useRealtimeInvalidate("tasks-board", "tasks", [qk.tasks]);
  const photos = useQuery({
    queryKey: qk.taskPart("task-157", "slots"),
    queryFn: readSlots,
  });
  return <><output data-testid="creator-photo-count">{photos.data?.length ?? 0}</output>
    <ul aria-label="Фотографии креатора">{photos.data?.map(id=><li key={id}>{id}</li>)}</ul></>
}

function mount() {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const invalidate = vi.spyOn(client, "invalidateQueries").mockResolvedValue(undefined);
  const view = render(
    <QueryClientProvider client={client}>
      <Probe />
    </QueryClientProvider>,
  );
  return { ...view, invalidate };
}

beforeEach(() => {
  vi.useFakeTimers();
  live.onMessage = null;
  live.onConnection = null;
  live.topic = "";
  live.channelPrivate = true;
  live.removeChannel.mockClear();
  sessionStorage.setItem("crm-local-session", JSON.stringify({
    id: "employee", login: "employee", token: "a".repeat(64),
    expiresAt: Date.now() + 60_000,
  }));
});

afterEach(() => {
  cleanup();
  sessionStorage.clear();
  vi.useRealTimers();
});

describe("Task status updates across user sessions", () => {
  it("subscribes to a data-free broadcast and refreshes board and open task queries", () => {
    const { invalidate } = mount();
    expect(live.topic).toBe(CRM_TASK_LIST_REALTIME_TOPIC);
    expect(live.channelPrivate).toBe(false);
    expect(live.onMessage).toBeTypeOf("function");
    act(() => {
      live.onMessage?.();
      vi.advanceTimersByTime(0);
    });
    expect(invalidate).toHaveBeenCalledWith({ queryKey: qk.tasks });
    expect(invalidate).toHaveBeenCalledWith({ queryKey: ["task"] });
  });


  it("replaces stale creator gallery data after a manager deletes one photo and adds another", async () => {
    let database = ["original-1", "original-2", "original-3", "deleted-photo"];
    const readSlots = vi.fn(async () => [...database]);
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={client}>
        <CreatorGalleryProbe readSlots={readSlots} />
      </QueryClientProvider>,
    );
    // React Query schedules observer notifications through timers, not only
    // microtasks; flush both before asserting on the rendered gallery.
    await act(async () => { await vi.advanceTimersByTimeAsync(1); });
    expect(screen.getByTestId("creator-photo-count")).toHaveTextContent("4");
    expect(screen.getByText("deleted-photo")).toBeInTheDocument();

    // A different logged-in user's mutation was committed in PostgreSQL.
    database = ["original-1", "original-2", "original-3", "replacement-photo"];
    await act(async () => {
      live.onMessage?.();
      await vi.advanceTimersByTimeAsync(800);
      await vi.advanceTimersByTimeAsync(1);
    });

    expect(readSlots).toHaveBeenCalledTimes(2);
    // A replacement may leave the count unchanged; check the rendered identity
    // and the authoritative query cache rather than just the number of photos.
    expect(screen.getByTestId("creator-photo-count")).toHaveTextContent("4");
    expect(screen.getByText("replacement-photo")).toBeInTheDocument();
    expect(screen.queryByText("deleted-photo")).not.toBeInTheDocument();
    expect(client.getQueryData(qk.taskPart("task-157", "slots"))).toEqual(database);
  });

  it("polls within four seconds when the realtime connection is unavailable", () => {
    const { invalidate } = mount();
    act(() => { vi.advanceTimersByTime(4_000); });
    expect(invalidate).toHaveBeenCalledWith({ queryKey: qk.tasks });
  });

  it("does not refresh protected queries after the local session disappears", () => {
    const { invalidate } = mount();
    sessionStorage.removeItem("crm-local-session");
    act(() => {
      live.onMessage?.();
      vi.advanceTimersByTime(0);
    });
    expect(invalidate).not.toHaveBeenCalled();
  });

  it("removes the realtime subscription when leaving the task list", () => {
    const { unmount } = mount();
    unmount();
    expect(live.removeChannel).toHaveBeenCalledTimes(1);
  });
});
