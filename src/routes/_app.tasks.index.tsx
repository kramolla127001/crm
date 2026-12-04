import { createFileRoute } from "@tanstack/react-router";

// The list itself lives in the /tasks layout (_app.tasks.tsx); the index match
// renders nothing so that only the list is visible.
export const Route = createFileRoute("/_app/tasks/")({
  head: () => ({
    meta: [
      { title: "Заявки — Контент-продакшн CRM" },
      { name: "description", content: "Канбан и таблица заявок на AI-контент с фильтрами и дедлайнами." },
      { property: "og:title", content: "Заявки — Контент-продакшн CRM" },
      { property: "og:description", content: "Канбан и таблица заявок на AI-контент." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: () => null,
});
