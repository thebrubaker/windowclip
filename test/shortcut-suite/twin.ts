// src/shortcut.ts against the shared table.
import { readFileSync } from "node:fs";
import { parseShortcut, parseShortcutList } from "../../src/shortcut";

const cases = JSON.parse(readFileSync(process.argv[2], "utf8")) as { in: string; text?: string; problem?: string }[];
const wrong = cases
  .map((c) => ({ c, p: parseShortcut(c.in) }))
  .filter(({ c, p }) => p.text !== c.text || p.problem !== c.problem)
  .map(({ c, p }) => `${c.in} → ${p.text ?? "nil"} / ${p.problem ?? "nil"}`);
console.log(`  ${wrong.length ? "FAIL" : "PASS"}  TypeScript parser matches the table: ${wrong.length ? wrong.join("; ") : `${cases.length} cases`}`);

const lists = JSON.parse(readFileSync(process.argv[3], "utf8")) as { in: unknown; shortcuts: string[]; problems: string[] }[];
const wrongLists = lists
  .map((c) => ({ c, p: parseShortcutList(c.in ?? undefined) }))
  .filter(({ c, p }) => JSON.stringify(p) !== JSON.stringify({ shortcuts: c.shortcuts, problems: c.problems }))
  .map(({ c, p }) => `${JSON.stringify(c.in)} → ${JSON.stringify(p)}`);
console.log(`  ${wrongLists.length ? "FAIL" : "PASS"}  TypeScript list reading matches the table: ${wrongLists.length ? wrongLists.join("; ") : `${lists.length} cases`}`);
process.exit(wrong.length || wrongLists.length ? 1 : 0);
