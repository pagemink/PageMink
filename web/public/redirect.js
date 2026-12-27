// The converter used to live at the root, so old links such as /#/docs now belong to /app.
if (location.hash.startsWith("#/")) location.replace("/app" + location.hash);

// Motion follows the system setting, unless the visitor pressed Play motion here.
{
  let choice;
  try { choice = localStorage.getItem("pagemink-motion"); } catch { /* Storage may be off. */ }
  if (choice === "on" || !matchMedia("(prefers-reduced-motion: reduce)").matches) document.documentElement.classList.add("moves");
}
