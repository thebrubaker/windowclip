/** The quick-take shortcuts, twin of QuickShortcut.parse and parseList in app/Sources/QuickShortcut.swift.
 *  test/shortcut-suite holds both to one table. */

export const DEFAULT_SHORTCUT = "cmd+shift+;";
const CAPS_LOCK_TWICE = "capslock twice";

const MODIFIERS: { name: string; aliases: string[] }[] = [
  { name: "cmd", aliases: ["cmd", "command"] },
  { name: "ctrl", aliases: ["ctrl", "control"] },
  { name: "opt", aliases: ["opt", "option", "alt"] },
  { name: "shift", aliases: ["shift"] },
];

const KEYS = new Set<string>([
  ..."abcdefghijklmnopqrstuvwxyz0123456789",
  ";", "'", ",", ".", "/", "[", "]", "\\", "-", "=", "`", "space",
  ...Array.from({ length: 20 }, (_, i) => `f${i + 1}`),
]);

/** Keys no keyboard types text with and no app uses, so they may start a take alone. */
const STANDALONE = new Set(Array.from({ length: 8 }, (_, i) => `f${i + 13}`));

export type ParsedShortcut = { text: string; problem?: undefined } | { text?: undefined; problem: string };

export function parseShortcut(raw: string): ParsedShortcut {
  const lower = raw.trim().toLowerCase();
  if (lower === CAPS_LOCK_TWICE || lower === "caps lock twice") return { text: CAPS_LOCK_TWICE };
  if (lower.includes("capslock") || lower.includes("caps lock")) {
    return { problem: `caps lock works only alone and pressed twice; write it as ${CAPS_LOCK_TWICE}` };
  }
  const parts = lower.split("+");
  const key = parts[parts.length - 1];
  if (!key || parts.slice(0, -1).includes("")) {
    return { problem: "write it as modifiers and one key joined by +, like cmd+;" };
  }
  const names: string[] = [];
  for (const part of parts.slice(0, -1)) {
    const modifier = MODIFIERS.find((m) => m.aliases.includes(part));
    if (!modifier) return { problem: `${part} is not a modifier (cmd, ctrl, opt, shift)` };
    if (names.includes(modifier.name)) return { problem: `${modifier.name} appears twice` };
    names.push(modifier.name);
  }
  if (key === "esc" || key === "escape") return { problem: "esc cancels a quick take, so it can't start one" };
  if (!KEYS.has(key)) {
    return { problem: `${key} is not a key it knows (a-z, 0-9, ; ' , . / [ ] \\ - = \`, space, f1-f20)` };
  }
  if (!names.some((n) => n === "cmd" || n === "ctrl" || n === "opt") && !STANDALONE.has(key)) {
    return { problem: "it needs cmd, ctrl or opt, or it would take that key from every app; f13-f20 can go alone" };
  }
  const ordered = MODIFIERS.map((m) => m.name).filter((n) => names.includes(n));
  const text = [...ordered, key].join("+");
  if (text === "cmd+opt+r") return { problem: "cmd+opt+r is the picker's shortcut" };
  return { text };
}

/** The file's `"shortcut"`: absent, one string, or a list of them. Every usable
 *  entry is kept; with none left, the default. */
export function parseShortcutList(value: unknown): { shortcuts: string[]; problems: string[] } {
  if (value === undefined || value === null) return { shortcuts: [DEFAULT_SHORTCUT], problems: [] };
  if (typeof value === "string") {
    const parsed = parseShortcut(value);
    if (parsed.text !== undefined) return { shortcuts: [parsed.text], problems: [] };
    return { shortcuts: [DEFAULT_SHORTCUT], problems: [`shortcut "${value}" not understood (${parsed.problem}); using ${DEFAULT_SHORTCUT}`] };
  }
  if (!Array.isArray(value)) {
    return { shortcuts: [DEFAULT_SHORTCUT], problems: [`shortcut ${JSON.stringify(value)} is not text; using ${DEFAULT_SHORTCUT}`] };
  }
  const shortcuts: string[] = [];
  const problems: string[] = [];
  value.forEach((entry, i) => {
    if (typeof entry !== "string") return problems.push(`shortcut entry ${i + 1} is not text; skipped`);
    const parsed = parseShortcut(entry);
    if (parsed.text === undefined) return problems.push(`shortcut "${entry}" not understood (${parsed.problem}); skipped`);
    if (shortcuts.includes(parsed.text)) return problems.push(`shortcut "${entry}" repeats "${parsed.text}" earlier in the list; skipped`);
    shortcuts.push(parsed.text);
  });
  if (shortcuts.length === 0) {
    problems.push(`no usable shortcut in the list; using ${DEFAULT_SHORTCUT}`);
    shortcuts.push(DEFAULT_SHORTCUT);
  }
  return { shortcuts, problems };
}
