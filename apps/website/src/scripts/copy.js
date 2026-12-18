const ja = document.documentElement.lang === "ja";
for (const button of document.querySelectorAll("[data-blog-copy]")) {
  const block = button.closest(".code-block");
  const code = block.querySelector("code");
  const status = block.querySelector('[role="status"]');
  let resetTimer;
  let copying = false;
  button.addEventListener("click", async () => {
    if (copying) return;
    copying = true;
    try {
      await navigator.clipboard.writeText(code.textContent);
      button.setAttribute("data-copied", "");
      status.textContent = ja ? "コピーしました" : "Copied";
    } catch {
      button.removeAttribute("data-copied");
      status.textContent = ja ? "コピーできませんでした" : "Copy failed";
      window.getSelection()?.selectAllChildren(code);
    }
    copying = false;
    clearTimeout(resetTimer);
    resetTimer = setTimeout(() => {
      button.removeAttribute("data-copied");
      status.textContent = "";
    }, 2000);
  });
}
