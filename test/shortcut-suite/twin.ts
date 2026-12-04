// src/shortcut.ts against the shared table.
import { readFileSync } from "node:fs";
import { parseShortcut } from "../../src/shortcut";

const cases = JSON.parse(readFileSync(process.argv[2], "utf8")) as { in: string; text?: string; problem?: string }[];
const wrong = cases
  .map((c) => ({ c, p: parseShortcut(c.in) }))
  .filter(({ c, p }) => p.text !== c.text || p.problem !== c.problem)
  .map(({ c, p }) => `${c.in} → ${p.text ?? "nil"} / ${p.problem ?? "nil"}`);
console.log(`  ${wrong.length ? "FAIL" : "PASS"}  TypeScript parser matches the table: ${wrong.length ? wrong.join("; ") : `${cases.length} cases`}`);
process.exit(wrong.length ? 1 : 0);
