import type { AssetKind, Priority, ReviewState, Role, TaskStatus } from "./types";

export type Tone = "neutral" | "info" | "progress" | "warn" | "success" | "danger" | "design";

export const ROLE_LABELS: Record<string, string> = {
  superuser: "Superuser",
  technical_specialist: "Тех. специалист",
  production_head: "Руководитель производства",
  sales_head: "Руководитель продаж",
  sales_manager: "Менеджер",
  creator: "Креатор",
  stylist: "Стилист",
  designer: "Дизайнер",
  pending: "Ожидает роли",
};

export const STATUS_LABELS: Record<TaskStatus, string> = {
  to_do: "К выполнению",
  stylist: "У стилиста",
  in_progress: "В работе",
  review: "Проверка",
  rework: "Доработка",
  ready: "Готово",
  testing: "Тестирование",
  design: "Дизайн",
  design_review: "Согласование дизайна",
  design_rework: "Доработка дизайна",
  completed: "Завершено",
  cancelled: "Отменено",
};

/** Dropdown wording only; Kanban continues to use STATUS_LABELS. */
export const STATUS_OPTION_LABELS: Record<TaskStatus,string> = {...STATUS_LABELS, review:"Проверка креатора"};

export const STATUS_TONES: Record<TaskStatus, Tone> = {
  to_do: "neutral",
  stylist: "info",
  in_progress: "progress",
  review: "warn",
  rework: "danger",
  ready: "success",
  testing: "info",
  design: "design",
  design_review: "warn",
  design_rework: "danger",
  completed: "success",
  cancelled: "neutral",
};

export const PRIORITY_LABELS: Record<Priority, string> = {
  Low: "Низкий",
  Medium: "Средний",
  High: "Высокий",
};

export const PRIORITY_TONES: Record<Priority, Tone> = {
  Low: "neutral",
  Medium: "warn",
  High: "danger",
};

export const ASSET_KIND_LABELS: Record<AssetKind, string> = {
  manager_reference: "Референсы менеджера",
  stylist_reference: "Референсы стилиста",
  ai: "AI-изображения",
  design: "Дизайн",
  test_screenshot: "Тестирование",
};

export const REVIEW_STATE_LABELS: Record<ReviewState, string> = {
  pending: "Ожидает",
  approved: "Утверждено",
  rejected: "На доработке",
};

export const REVIEW_STATE_TONES: Record<ReviewState, Tone> = {
  pending: "neutral",
  approved: "success",
  rejected: "danger",
};

export const ROUTE_LABELS: Record<string, string> = {
  testing: "Тестирование",
  design: "Дизайн",
};

export const ACTION_LABELS: Record<string, string> = {
  comment: "Добавлен комментарий",
  task_flagged: "Заявка отмечена",
  task_unflagged: "Отметка заявки снята",
  assign_secondary_manager: "Изменён второй менеджер",
  create: "Заявка создана",
  created: "Заявка создана",
  claim: "Взята в работу",
  claim_stylist: "Стилист взял заявку в работу",
  claim_design: "Дизайнер взял заявку в работу",
  set_stylist: "Передана в очередь стилистов",
  route_styling: "Передана в очередь стилистов",
  finish_stylist: "Стилизация завершена",
  submit_ai: "AI-изображения отправлены на согласование",
  stylist_review: "AI-изображения утверждены стилистом",
  approve_ai: "AI-изображения утверждены",
  reject_ai: "AI-изображения возвращены на доработку",
  start_test: "Тестирование запущено",
  finish_test: "Тестирование завершено",
  update_testing_notes: "Обновлён текст тестирования",
  assign: "Назначены исполнители",
  submit_design: "Дизайн отправлен на согласование",
  approve_design: "Дизайн утверждён",
  reject_design: "Дизайн возвращён на доработку",
  update: "Заявка изменена",
  deadline: "Изменён срок исполнения",
  edit_dates: "Исправлена фактическая дата заявки",
  cancel: "Заявка отменена",
  create_slot: "Добавлен слот материала",
  add_version: "Загружена версия файла",
  asset_version: "Загружена версия фотографии",
  asset_removed: "Фотография удалена или скрыта",
  stylist_bypass: "Решение без подтверждения стилиста",
  status_change: "Смена статуса",
  change_status: "Статус изменён вручную",
};

export const REJECTION_REASONS = [
  "Не соответствует ТЗ",
  "Искажён товар (форма, цвет, фактура)",
  "Артефакты генерации",
  "Композиция / ракурс",
  "Свет и цвет",
  "Фон / окружение",
  "Не учтены замечания стилиста",
  "Другое",
];

export const FIELD_LABELS: Record<string, string> = {
  product_url: "Ссылка на товар",
  ld_article: "LD артикул",
  description: "Описание",
  requested_photos: "Кол-во фото",
  source_url: "Источник",
  priority: "Приоритет",
  status: "Статус",
  deadline_at: "Срок исполнения",
  started_at: "Дата начала работы",
  completed_at: "Дата завершения",
  creator_id: "Креатор",
  stylist_id: "Стилист",
  designer_id: "Дизайнер",
  stylist_required: "Нужен стилист",
  current_cycle: "Цикл AI",
  design_cycle: "Цикл дизайна",
  reason: "Причина",
  comment: "Комментарий",
  bypass_reason: "Причина обхода",
  notes: "Заметки",
  used_main: "Использовано как основное",
  slot_ids: "Фото",
  reviewer_role: "Роль решения",
  category_id: "Категория",
  kind: "Тип",
  filename: "Файл",
  slot_id: "Слот",
  version_number: "Версия",
  cycle: "Цикл",
  required: "Нужен стилист",
};