import { useEffect, useState, type FormEvent } from "react";
import { createFileRoute, useNavigate } from "@tanstack/react-router";
import { KeyRound, Loader2, ShieldAlert } from "lucide-react";
import { useAuth } from "@/hooks/use-auth";
import { signInLocal, LocalApiError } from "@/lib/local-client";
import { loginNotice, type LoginNotice } from "@/lib/login-lockout";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

export const Route = createFileRoute("/login")({
  ssr: false,
  head: () => ({
    meta: [
      { title: "Вход — Контент-продакшн CRM" },
      { name: "description", content: "Вход для сотрудников по логину и паролю." },
    ],
  }),
  component: LoginPage,
});

function LoginPage() {
  const { session, ready } = useAuth();
  const navigate = useNavigate();
  const [login, setLogin] = useState("");
  const [password, setPassword] = useState("");
  const [loading, setLoading] = useState(false);
  const [notice,setNotice] = useState<LoginNotice | null>(null);

  useEffect(() => {
    if (ready && session) void navigate({ to: "/requests" });
  }, [ready, session, navigate]);

  const submit = async (event: FormEvent) => {
    event.preventDefault();
    setLoading(true);
    setNotice(null);
    try {
      await signInLocal(login,password);
      await navigate({ to: "/requests" });
    } catch (cause) {
      setNotice(loginNotice(cause instanceof LocalApiError ? {
        message:cause.message,
        ...(cause.code?{code:cause.code}:{}),
        ...(cause.details?{details:cause.details}:{}),
      } : {
        message:cause instanceof Error ? cause.message : "Не удалось войти",
      }));
      if(!(cause instanceof LocalApiError&&cause.code==="LOGIN_RATE_LIMITED"))setPassword("");
    } finally {
      setLoading(false);
    }
  };

  return (
    <main className="flex min-h-screen min-h-dvh items-center justify-center bg-background px-4 py-10  sm:px-6">
      <section aria-labelledby="login-title" className="w-full max-w-[420px] rounded-2xl border border-border bg-card px-6 py-8 shadow-xl shadow-foreground/10    sm:px-9 sm:py-10">
        <h1 id="login-title" className="mb-8 text-center text-2xl font-semibold tracking-tight text-foreground ">
          Вход в CRM
        </h1>

        {notice && <div role="alert" aria-live="polite"
          className={`mb-6 space-y-1 rounded-lg border px-4 py-3 text-sm ${notice.severity==="danger"
            ?"border-tone-danger/40 bg-tone-danger/10 text-tone-danger"
            :"border-tone-warn/40 bg-tone-warn/10 text-tone-warn"}`}>
          <div className="flex items-center gap-2 font-semibold">
            <ShieldAlert className="size-4 shrink-0" aria-hidden="true"/>
            {notice.title}
          </div>
          <p className="leading-relaxed">{notice.message}</p>
        </div>}

        <form onSubmit={submit} className="space-y-5">
          <div className="space-y-2">
            <Label htmlFor="login-name" className="text-sm font-medium text-text-secondary ">Логин</Label>
            <Input id="login-name" autoComplete="username" required value={login}
              onChange={event => {
               setLogin(event.target.value);setNotice(null);
              }} placeholder="ivanov"
              className="h-11 border-input bg-card text-foreground placeholder:text-muted-foreground    "/>
          </div>
          <div className="space-y-2">
            <Label htmlFor="login-password" className="text-sm font-medium text-text-secondary ">Пароль</Label>
            <Input id="login-password" type="password" autoComplete="current-password"
              required value={password} onChange={event => setPassword(event.target.value)}
              className="h-11 border-input bg-card text-foreground   "/>
          </div>
          <Button type="submit"
            className="h-11 w-full bg-primary font-semibold text-primary-foreground hover:bg-accent-hover active:bg-accent-active"
            disabled={loading}>
            {loading ? <Loader2 className="animate-spin" /> : <KeyRound className="size-4" />} Войти
          </Button>
        </form>
      </section>
    </main>
  );
}
