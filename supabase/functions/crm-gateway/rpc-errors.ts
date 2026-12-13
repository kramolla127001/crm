import { respond } from "./http.ts";

// SQLSTATE controls the HTTP status. For legacy P0001 exceptions only
// explicit authorization messages are treated as permission failures.
export function rpcErrorStatus(error: { code?: string; message?: string }): number {
  if (error.code === "28000" || error.code === "28P01") return 401;
  if (error.code === "42501") return 403;
  if (["23503", "23505", "40001", "55000"].includes(error.code ?? "")) return 409;
  if (["PGRST202", "42883"].includes(error.code ?? "")) return 503;
  if (["22023", "22P02", "22007", "22008", "23514"].includes(error.code ?? "")) return 422;
  if (["57014", "55P03"].includes(error.code ?? "")) return 409;
  const message = (error.message ?? "").trim();
  if (/^(?:сессия истекла|сессия недействительна|неверный логин или пароль)/i.test(message)) return 401;
  if (/^(?:недостаточно прав|нет прав|нет доступа|заявка недоступна|только superuser|only superuser|forbidden|not allowed|not permitted|not found or forbidden)/i.test(message)) return 403;
  return 400;
}

// Preserve actionable, explicitly known business failures. All other database
// diagnostics stay in server logs instead of reaching browsers.
export function safeRpcResponse(error: {code?:string;message?:string;details?:string}) {
  if(error.code==="P0001" && error.details==="CRM_REQUIRED_FIELDS") {
    return respond({error:"Не выполнены обязательные условия полей. Проверьте форму или обратитесь к администратору.",code:"CRM_REQUIRED_FIELDS"},409);
  }
  if(error.code==="P0001" && error.details==="CRM_COMPLETION_REQUIRED") {
    return respond({error:"Не набрано необходимое количество подтверждений ответственных.",code:"CRM_COMPLETION_REQUIRED"},409);
  }
  if(error.code==="P0001" && error.details==="CRM_WIP_LIMIT") {
    return respond({error:"Достигнут лимит нагрузки. Освободите место или выберите другое назначение.",code:"CRM_WIP_LIMIT"},409);
  }
  const status=rpcErrorStatus(error);
  const message=(error.message??"").trim();
  const knownMessages: Array<[RegExp,string]> = [
    [/^Заявка закрыта$/i,"Заявка уже закрыта. Обновите карточку."],
    [/^Этап не найден/i,"Этап больше не доступен. Обновите карточку заявки."],
    [/^Файл версии уже удалён/i,"Эта версия удалена по сроку хранения."],
    [/^Версия сейчас очищается/i,"Версия сейчас очищается. Обновите карточку."],
    [/^Файл версии отсутствует/i,"Исходный файл версии отсутствует в хранилище."],
    [/^Версия не найдена$/i,"Выбранная версия больше не найдена."],
    [/^Выбор версии разрешён/i,"Выбирать прошлую версию можно только при доработке назначенных фотографий."],
    [/^Нельзя прикрепить более 20 фотографий/i,"В этой группе уже 20 фотографий. Удалите лишние перед загрузкой."],
     [/^Нельзя прикрепить более 15 фотографий/i,"В этой группе уже 15 фотографий. Удалите лишние перед загрузкой."],
    [/^К комментарию можно приложить не более 15/i,"К одному комментарию можно приложить максимум 15 фотографий."],
    [/^Файл не найден или превышен лимит/i,"Фотография отсутствует или превышает 15 МБ."],
    [/^Неверный текущий пароль$/i,"Текущий пароль указан неверно."],
    [/^Сотрудник не найден$/i,"Сотрудник не найден. Обновите список."],
    [/^Категория не найдена/i,"Категория не найдена или уже удалена."],
    [/^Заявка удаляется/i,"Заявка удаляется. Повторите действие позже."],
    [/^Cannot submit AI$/i,"Отправка AI-фотографий доступна назначенному креатору на этапе подготовки или доработки."],
    [/^Missing AI images or replacements$/i,"Для проверки нужна хотя бы одна AI-фотография. Замените все отклонённые фотографии."],
    [/^Cannot submit design$/i,"Отправка дизайна доступна на этапе дизайна или его доработки."],
    [/^Cannot approve design$/i,"Утвердить дизайн можно только на этапе согласования."],
    [/^Rejection reason required$/i,"Укажите причину возврата фотографии на доработку."],
    [/^Сначала возьмите заявку в работу/i,"Сначала закрепите заявку за собой, затем повторите действие."],
    [/^Для отправки дизайна загрузите хотя бы одну фотографию/i,"Добавьте хотя бы одну фотографию дизайна перед отправкой."],
    [/^Замените отклонённые фотографии дизайна/i,"Замените все отклонённые фото дизайна перед новой проверкой."],
    [/^Нельзя утвердить неполный комплект дизайна/i,"Нельзя утвердить дизайн, пока есть отклонённые или отсутствующие фотографии."],
    [/^Для проверки нужны AI-изображения/i,"Загрузите AI-изображения перед проверкой."],
    [/^Материал удалён или удаляется/i,"Материал больше не доступен. Обновите заявку."],
    [/^Upload not found$/i,"Загрузка не найдена в хранилище. Повторите передачу файла."],
    [/^Артикул отсутствует в каталоге товаров/i,"Артикул отсутствует в каталоге товаров. Выберите другой."],
    [/^Категория товара недоступна/i,"Категория товара недоступна. Обратитесь к администратору."],
    [/^Not permitted to version this slot$/i,"Добавление новой версии запрещено для данного этапа или фотографии."],
    [/^Не удалось сохранить/i,"Не удалось сохранить изменения. Проверьте данные и повторите попытку."],
  ];
  const known=knownMessages.find(([pattern])=>pattern.test(message));
  const publicMessage=known?.[1] ??
    (status===401?"Сессия истекла. Войдите снова.":
     status===403?"Недостаточно прав для этого действия.":
     status===409?"Данные изменились или операция конфликтует с другой. Обновите карточку и повторите.":
     status===503?"Серверная операция временно недоступна. Обратитесь к администратору.":
     status===422?"Параметры не соответствуют правилам операции. Проверьте введённые данные.":
     status===400?"Не удалось выполнить действие. Проверьте введённые данные и попробуйте снова.":
     "Внутренняя ошибка сервера. Повторите попытку позже.");
  console.error("CRM RPC failure",{code:error.code,status});
  return respond({error:publicMessage,code:error.code??"CRM_REQUEST_FAILED"},status);
}
// Do not expose index names, DB fields or raw uniqueness errors to end users.
// PostgreSQL remains the source of truth for concurrent task creation/updates.
export function taskConflictResponse(error: { code?: string; message?: string; details?: string }) {
  const diagnostic = [error.message, error.details].filter(Boolean).join(" ");
  if (error.code === "23505" && diagnostic.includes("tasks_active_article_category")) {
    return respond({
      error: "В выбранной категории уже есть незавершённая заявка с таким артикулом. Найдите её в списке заявок или измените артикул.",
      code: "TASK_ACTIVE_ARTICLE_DUPLICATE",
    }, 409);
  }
  if (error.code === "23505" &&
      diagnostic.includes("review_rejections_slot_id_cycle_stage_key")) {
    // A rejection was already recorded for this exact photo in the same
    // review cycle. Only the stable code and a workflow hint reach the UI.
    return respond({
      error: "Одна или несколько выбранных фотографий уже отправлялись на доработку в текущем цикле проверки. " +
        "Повторно отклонить их в этом же цикле нельзя. Загрузите исправленные версии и отправьте заявку " +
        "на новую проверку. Если это уже новая проверка, обновите заявку и проверьте её статус.",
      code: "REWORK_REJECTION_ALREADY_RECORDED",
    }, 409);
  }
  return safeRpcResponse(error);
}
