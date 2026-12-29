/** Dark or light, remembered between visits and shared with the datasheet. */

const KEY = "pe-theme";

/** @returns {string} */
function saved() {
  try {
    return window.localStorage.getItem(KEY) ?? "dark";
  } catch {
    return "dark"; // storage can be blocked
  }
}

/** @param {string} theme */
function save(theme) {
  try {
    window.localStorage.setItem(KEY, theme);
  } catch {
    // The choice then lasts for this visit only.
  }
}

/** @param {HTMLElement} control @param {() => void} changed called after every change */
export function bindTheme(control, changed) {
  /** @param {string} theme */
  const show = (theme) => {
    document.documentElement.setAttribute("data-theme", theme);
    control.textContent = theme === "dark" ? "Light" : "Dark";
    control.setAttribute("aria-label", `Switch to the ${theme === "dark" ? "light" : "dark"} theme`);
  };
  show(saved() === "light" ? "light" : "dark");
  control.addEventListener("click", () => {
    const next = document.documentElement.getAttribute("data-theme") === "dark" ? "light" : "dark";
    save(next);
    show(next);
    changed();
  });
}
