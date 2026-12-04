export function renderErrorPage(): string {
  return `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>This page didn't load</title>
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <!-- The stand-alone fatal page cannot load app CSS, but honors the same two palettes. -->
    <script>try{var d=localStorage.getItem('tm-theme')==='dark';document.documentElement.classList.toggle('dark',d);document.documentElement.style.colorScheme=d?'dark':'light'}catch(e){}</script>
    <style>
      :root { --background:#EEECE0;--foreground:#171717;--card:#FFFEFA;--muted-foreground:#666056;--primary:#4F0005;--primary-foreground:#EEECE0;--primary-hover:#6B1018;--border:#D8D1C5; }
      html.dark { --background:#171717;--foreground:#EEECE0;--card:#252020;--muted-foreground:#B8AEA4;--primary:#9F8151;--primary-foreground:#171717;--primary-hover:#C2A674;--border:#55453D; }
      body { font: 15px/1.5 system-ui, -apple-system, sans-serif; background:var(--background);color:var(--foreground);display:grid;place-items:center;min-height:100vh;margin:0;padding:1.5rem; }
      .card { max-width: 28rem; width: 100%; text-align: center; padding: 2rem; background:var(--card); }
      h1 { font-size: 1.25rem; margin: 0 0 0.5rem; }
      p { color:var(--muted-foreground); margin: 0 0 1.5rem; }
      .actions { display:flex;gap:0.5rem;justify-content:center;flex-wrap:wrap; }
      a, button { padding:0.5rem 1rem;border-radius:0.375rem;font:inherit;cursor:pointer;text-decoration:none;border:1px solid transparent; }
      .primary { background:var(--primary);color:var(--primary-foreground); }
      .primary:hover { background:var(--primary-hover); }
      .secondary { background:var(--card);color:var(--foreground);border-color:var(--border); }
    </style>
  </head>
  <body>
    <div class="card">
      <h1>This page didn't load</h1>
      <p>Something went wrong on our end. You can try refreshing or head back home.</p>
      <div class="actions">
        <button class="primary" onclick="location.reload()">Try again</button>
        <a class="secondary" href="/">Go home</a>
      </div>
    </div>
  </body>
</html>`;
}
