import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { ChevronDown, KeyRound, LogOut, Moon, Settings2, Sun } from "lucide-react";
import { useAuth, useMe } from "@/hooks/use-auth";
import { useTheme } from "@/hooks/use-theme";
import { gateway } from "@/lib/local-client";
import { ROLE_LABELS } from "@/lib/labels";
import { personName } from "@/lib/format";
import { hasPermission } from "@/lib/permissions";
import { changeOwnPassword, updateOwnKanbanScrollMode, updateOwnProfile, qk } from "@/lib/api";
import { KanbanScrollSettings } from "@/components/layout/kanban-scroll-settings";
import { normalizeKanbanScrollMode, type KanbanScrollMode } from "@/lib/kanban-scroll-mode";
import type { Profile } from "@/lib/types";
import { Avatar } from "@/components/common";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Dialog, DialogContent, DialogDescription, DialogFooter,
  DialogHeader, DialogTitle,
} from "@/components/ui/dialog";
import {
  DropdownMenu, DropdownMenuContent, DropdownMenuItem,
  DropdownMenuLabel, DropdownMenuSeparator, DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { toast } from "@/lib/toast";

/** Account and theme actions belong to the right-hand side of the top bar. */
export function AccountControls() {
  const me = useMe();
  const { signOut, refetchProfile, user } = useAuth();
  const { theme, preference, setPreference, toggle } = useTheme();
  const qc = useQueryClient();

  const canEdit = hasPermission(me, "profile.edit_self");
  const canChangePassword = hasPermission(me, "profile.change_password");
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [profileName, setProfileName] = useState("");
  const [profileTelegram, setProfileTelegram] = useState("");
  const [profileSaving, setProfileSaving] = useState(false);
  const [scrollSaving, setScrollSaving] = useState(false);
  const [passwordExpanded, setPasswordExpanded] = useState(false);
  const [oldPassword, setOldPassword] = useState("");
  const [newPassword, setNewPassword] = useState("");
  const [passwordAgain, setPasswordAgain] = useState("");
  const [passwordSaving, setPasswordSaving] = useState(false);
  const scrollMode = normalizeKanbanScrollMode(me.kanban_scroll_mode);

  const resetPasswordForm = () => {
    setOldPassword("");
    setNewPassword("");
    setPasswordAgain("");
  };

  const openSettings = (open: boolean) => {
    if (profileSaving || scrollSaving || passwordSaving) return;
    setSettingsOpen(open);
    setPasswordExpanded(false);
    resetPasswordForm();
    if (open) {
      setProfileName(me.full_name ?? "");
      setProfileTelegram(me.telegram ?? "");
    }
  };

  const submitProfile = async () => {
    if (!canEdit || profileSaving) return;
    const name = profileName.trim();
    const telegram = profileTelegram.trim();
    if (name.length < 2 || name.length > 160) {
      toast.error("ФИО должно содержать от 2 до 160 символов");
      return;
    }
    if (telegram.length > 100) {
      toast.error("Телеграмм не должен быть длиннее 100 символов");
      return;
    }
    setProfileSaving(true);
    try {
      // Login is immutable. Omitting telegram_id preserves the stored numeric ID.
      await updateOwnProfile({ full_name: name, telegram });
      qc.setQueryData<Profile | null>(qk.profile(me.id), old =>
        old ? { ...old, full_name: name, telegram } : old,
      );
      await Promise.all([
        qc.invalidateQueries({ queryKey: qk.profile(me.id) }),
        qc.invalidateQueries({ queryKey: qk.profiles }),
      ]);
      refetchProfile();
      toast.success("Личные данные сохранены");
    } catch (error) {
      toast.error(error instanceof Error ? error.message : "Не удалось сохранить профиль");
    } finally {
      setProfileSaving(false);
    }
  };

  const changeKanbanScrollMode = async (mode: KanbanScrollMode) => {
    if (scrollSaving || mode === scrollMode) return;
    setScrollSaving(true);
    try {
      const saved = await updateOwnKanbanScrollMode(mode);
      qc.setQueryData<Profile | null>(qk.profile(me.id), old =>
        old ? { ...old, kanban_scroll_mode: saved.mode } : old,
      );
      toast.success("Режим прокрутки сохранён");
    } catch (error) {
      toast.error(error instanceof Error ? error.message : "Не удалось сохранить настройку");
    } finally {
      setScrollSaving(false);
    }
  };

  const submitPassword = async () => {
    if (!canChangePassword || passwordSaving) return;
    if (!oldPassword) {
      toast.error("Введите текущий пароль");
      return;
    }
    if (newPassword.length < 10) {
      toast.error("Пароль должен быть не короче 10 символов");
      return;
    }
    if (newPassword !== passwordAgain) {
      toast.error("Пароли не совпадают");
      return;
    }
    setPasswordSaving(true);
    try {
      await changeOwnPassword(oldPassword, newPassword);
      resetPasswordForm();
      setPasswordExpanded(false);
      toast.success("Пароль изменён. Другие сеансы закрыты.");
    } catch (error) {
      toast.error(error instanceof Error ? error.message : "Ошибка изменения пароля");
    } finally {
      setPasswordSaving(false);
    }
  };

  const roleTitle = useQuery({
    queryKey: ["app-role-name", me.role],
    queryFn: async () => {
      const roles = await gateway<{ slug: string; name: string }[]>("roles");
      return roles.find((role) => role.slug === me.role)?.name;
    },
    staleTime: 30_000,
  });

  const roleName = roleTitle.data ?? ROLE_LABELS[me.role] ?? me.role;
  const login = me.login ?? user?.login ?? "";
  const profileChanged = profileName.trim() !== (me.full_name ?? "") ||
    profileTelegram.trim() !== (me.telegram ?? "");

  return (
    <div className="ml-auto flex min-w-0 shrink-0 items-center gap-1.5 sm:gap-2">
      <Button
        variant="ghost"
        size="icon"
        onClick={toggle}
        title="Переключить тему"
        aria-label={theme === "dark" ? "Включить светлую тему" : "Включить тёмную тему"}
        className="shrink-0"
      >
        {theme === "dark" ? <Sun /> : <Moon />}
      </Button>

      <DropdownMenu>
        <DropdownMenuTrigger asChild>
          <button
            type="button"
            aria-label={`Открыть меню профиля: ${personName(me)}`}
            title={`${personName(me)} · ${roleName}`}
            className="flex min-w-0 max-w-60 items-center gap-2 rounded-md px-2 py-1 text-left transition-colors hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring data-[state=open]:bg-accent"
          >
            <Avatar person={me} className="size-8 shrink-0 text-xs" />
            <span className="hidden min-w-0 flex-col sm:flex">
              <span className="truncate text-xs font-semibold leading-4">{personName(me)}</span>
              <span className="truncate text-[11px] leading-4 text-muted-foreground">{roleName}</span>
            </span>
            <ChevronDown aria-hidden="true" className="hidden size-3.5 shrink-0 text-muted-foreground sm:block" />
          </button>
        </DropdownMenuTrigger>
        <DropdownMenuContent align="end" sideOffset={6} className="w-64">
          <DropdownMenuLabel className="min-w-0">
            <span className="block truncate font-medium">{personName(me)}</span>
            <span className="block truncate text-xs font-normal text-muted-foreground">{roleName}</span>
          </DropdownMenuLabel>
          <DropdownMenuSeparator />
          <DropdownMenuItem onSelect={() => openSettings(true)}>
            <Settings2 />
            Настройки
          </DropdownMenuItem>
          <DropdownMenuSeparator />
          <DropdownMenuItem onSelect={() => { void signOut(); }}>
            <LogOut />
            Выйти из аккаунта
          </DropdownMenuItem>
        </DropdownMenuContent>
      </DropdownMenu>

      <Dialog open={settingsOpen} onOpenChange={openSettings}>
        <DialogContent className="sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>Настройки</DialogTitle>
            <DialogDescription className="sr-only">Настройки учётной записи и интерфейса</DialogDescription>
          </DialogHeader>
          <div className="max-h-[min(72dvh,680px)] space-y-6 overflow-y-auto pr-5">
            <section className="space-y-3" aria-label="Личные данные">
              <h3 className="text-sm font-semibold">Личные данные</h3>
              <label className="block space-y-1.5 text-sm">
                <span>Логин</span>
                <Input
                  aria-label="Логин"
                  value={login}
                  disabled
                  readOnly
                  autoComplete="username"
                  className="cursor-not-allowed border-dashed bg-muted/70 text-muted-foreground disabled:opacity-70"
                />
              </label>

              <label className="block space-y-1.5 text-sm">
                <span>ФИО</span>
                <Input
                  aria-label="ФИО"
                  value={profileName}
                  onChange={e => setProfileName(e.target.value)}
                  autoComplete="name"
                  maxLength={160}
                  disabled={!canEdit || profileSaving}
                />
              </label>
              <label className="block space-y-1.5 text-sm">
                <span>Телеграмм</span>
                <Input
                  aria-label="Телеграмм"
                  value={profileTelegram}
                  onChange={e => setProfileTelegram(e.target.value)}
                  placeholder="@username"
                  maxLength={100}
                  disabled={!canEdit || profileSaving}
                />
              </label>
              {canEdit
                ? <div className="flex justify-end">
                    <Button type="button" size="sm" onClick={() => { void submitProfile(); }}
                      disabled={profileSaving || !profileChanged}>
                      {profileSaving ? "Сохранение…" : "Сохранить изменения"}
                    </Button>
                  </div>
                : <p className="text-xs text-muted-foreground">
                    Редактирование личных данных недоступно для вашей роли.
                  </p>}
            </section>

            {canChangePassword && <section className="space-y-3 border-t pt-4" aria-label="Безопасность">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <h3 className="text-sm font-semibold">Безопасность</h3>
                <Button type="button" variant="outline" size="sm"
                  disabled={passwordSaving}
                  aria-expanded={passwordExpanded}
                  onClick={() => {
                    if (passwordExpanded) resetPasswordForm();
                    setPasswordExpanded(!passwordExpanded);
                  }}>
                  <KeyRound className="mr-1.5 size-4" aria-hidden="true" />
                  {passwordExpanded ? "Скрыть смену пароля" : "Сменить пароль"}
                </Button>
              </div>
              {passwordExpanded && <div className="space-y-3">
                <p className="text-xs text-muted-foreground">Новый пароль — от 10 символов.</p>
                <label className="block space-y-1 text-sm">
                  <span>Текущий пароль</span>
                  <Input aria-label="Текущий пароль" type="password"
                    autoComplete="current-password" value={oldPassword}
                    disabled={passwordSaving} onChange={e => setOldPassword(e.target.value)}/>
                </label>
                <label className="block space-y-1 text-sm">
                  <span>Новый пароль</span>
                  <Input aria-label="Новый пароль" type="password"
                    autoComplete="new-password" value={newPassword}
                    disabled={passwordSaving} onChange={e => setNewPassword(e.target.value)}/>
                </label>
                <label className="block space-y-1 text-sm">
                  <span>Повторите новый пароль</span>
                  <Input aria-label="Повторите новый пароль" type="password"
                    autoComplete="new-password" value={passwordAgain}
                    disabled={passwordSaving} onChange={e => setPasswordAgain(e.target.value)}/>
                </label>
                <div className="flex justify-end">
                  <Button type="button" size="sm" disabled={passwordSaving}
                    onClick={() => { void submitPassword(); }}>
                    {passwordSaving ? "Обновление…" : "Обновить пароль"}
                  </Button>
                </div>
              </div>}
            </section>}

            <section className="space-y-3 border-t pt-4" aria-label="Настройки интерфейса">
              <h3 className="text-sm font-semibold">Интерфейс</h3>
              <div className="space-y-2">
                <p className="text-sm font-medium">Тема интерфейса</p>
                <div className="grid grid-cols-2 gap-2" role="group" aria-label="Режим темы">
                  {([
                    { value: "light", label: "Светлая" },
                    { value: "dark", label: "Тёмная" },
                  ] as const).map(option => (
                    <Button key={option.value} type="button" size="sm"
                      variant={preference===option.value?"default":"outline"}
                      aria-pressed={preference===option.value}
                      onClick={()=>setPreference(option.value)}>
                      {option.label}
                    </Button>
                  ))}
                </div>

              </div>
              <KanbanScrollSettings mode={scrollMode} disabled={scrollSaving}
                onChange={mode=>{void changeKanbanScrollMode(mode);}} />
            </section>
          </div>
          <DialogFooter>
            <Button type="button" variant="outline"
              disabled={profileSaving || scrollSaving || passwordSaving}
              onClick={() => openSettings(false)}>
              Закрыть
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
