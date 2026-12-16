import { createHash } from "node:crypto";
import { defineConfig, type Plugin } from "vite";

import { loadChangelogEntries } from "./src/lib/changelog";
import type { ChangelogEntry } from "./src/types";

const BOOTSTRAP_VIRTUAL_ID = "virtual:voicepi-changelogs-bootstrap";
const ARCHIVE_URL_VIRTUAL_ID = "virtual:voicepi-changelogs-archive-url";
const DEV_ARCHIVE_PATH = "/@voicepi-changelogs-archive.json";

interface CompactChangelogEntry {
  version: string;
  title?: string;
  summary?: string;
  sections?: ChangelogEntry["sections"];
}

function compactEntry(entry: ChangelogEntry, includeSections: boolean): CompactChangelogEntry {
  const compact: CompactChangelogEntry = { version: entry.version };
  if (entry.title !== `VoicePi v${entry.version}`) {
    compact.title = entry.title;
  }
  if (includeSections) {
    compact.sections = entry.sections;
  } else {
    const summary = entry.sections.find((section) => section.title === "Highlights")?.body ?? entry.title;
    compact.summary = summary;
  }
  return compact;
}

function voicePiChangelogsPlugin(entries: ChangelogEntry[]): Plugin {
  const bootstrapEntries: CompactChangelogEntry[] = entries.map((entry, index) =>
    compactEntry(entry, index === 0)
  );
  const archiveEntries: CompactChangelogEntry[] = entries.slice(1).map((entry) =>
    compactEntry(entry, true)
  );
  const archiveJson = JSON.stringify(archiveEntries);
  const archiveHash = createHash("sha256").update(archiveJson).digest("hex").slice(0, 8);
  const archiveFileName = `assets/changelogs-archive-${archiveHash}.json`;

  let base = "/";
  let isBuild = false;

  return {
    name: "voicepi-changelogs",
    configResolved(config) {
      base = config.base.endsWith("/") ? config.base : `${config.base}/`;
      isBuild = config.command === "build";
    },
    configureServer(server) {
      server.middlewares.use(DEV_ARCHIVE_PATH, (_req, res) => {
        res.setHeader("Content-Type", "application/json; charset=utf-8");
        res.end(archiveJson);
      });
    },
    resolveId(id) {
      if (id === BOOTSTRAP_VIRTUAL_ID || id === ARCHIVE_URL_VIRTUAL_ID) {
        return `\0${id}`;
      }
      return undefined;
    },
    load(id) {
      if (id === `\0${BOOTSTRAP_VIRTUAL_ID}`) {
        return `export default ${JSON.stringify(bootstrapEntries)};`;
      }
      if (id === `\0${ARCHIVE_URL_VIRTUAL_ID}`) {
        const url = isBuild ? `${base}${archiveFileName}` : DEV_ARCHIVE_PATH;
        return `export default ${JSON.stringify(url)};`;
      }
      return undefined;
    },
    generateBundle() {
      this.emitFile({
        type: "asset",
        fileName: archiveFileName,
        source: archiveJson
      });
    }
  };
}

function minifyHtmlQuasi(quasi: string, insidePre: boolean): { text: string; insidePre: boolean } {
  if (!quasi.includes("<") && !quasi.includes(">")) {
    return { text: quasi, insidePre };
  }

  let out = "";
  let cursor = 0;
  let inPre = insidePre;

  while (cursor < quasi.length) {
    if (inPre) {
      const closeIndex = quasi.indexOf("</pre>", cursor);
      if (closeIndex === -1) {
        out += quasi.slice(cursor);
        break;
      }
      const end = closeIndex + 6;
      out += quasi.slice(cursor, end);
      cursor = end;
      inPre = false;
      continue;
    }

    const openIndex = quasi.indexOf("<pre", cursor);
    const segment = openIndex === -1 ? quasi.slice(cursor) : quasi.slice(cursor, openIndex);
    out += segment
      .replace(/>\s*\n\s*</g, "><")
      .replace(/>\s*\n\s*$/g, ">")
      .replace(/^\s*\n\s*</g, "<")
      .replace(/(<[a-zA-Z][^>]*?)\s*\n\s+/g, "$1 ")
      .replace(/\s*\n\s*>/g, ">")
      .replace(/(<(?:p|li|h[1-6]|figcaption|span|button|a|dt|dd|div)[^>]*>)\s*\n\s+/g, "$1")
      .replace(/\s*\n\s+(<\/(?:p|li|h[1-6]|figcaption|span|button|a|dt|dd|div)>)/g, "$1");

    if (openIndex === -1) {
      break;
    }
    cursor = openIndex;
    inPre = true;
  }

  return { text: out, insidePre: inPre };
}

function minifyTemplateLiterals(code: string): string {
  let result = "";
  let i = 0;
  const len = code.length;
  const exprBraceStack: number[] = [];
  const preStateStack: boolean[] = [];

  const scanTemplateQuasi = () => {
    let quasi = "";
    while (i < len) {
      const ch = code[i];
      if (ch === "\\" && i + 1 < len) {
        quasi += ch + code[i + 1];
        i += 2;
        continue;
      }
      if (ch === "`") {
        const topPre = preStateStack.pop() ?? false;
        const minified = minifyHtmlQuasi(quasi, topPre);
        result += minified.text + "`";
        i += 1;
        return;
      }
      if (ch === "$" && code[i + 1] === "{") {
        const topPre = preStateStack[preStateStack.length - 1] ?? false;
        const minified = minifyHtmlQuasi(quasi, topPre);
        preStateStack[preStateStack.length - 1] = minified.insidePre;
        result += minified.text + "${";
        exprBraceStack.push(0);
        i += 2;
        return;
      }
      quasi += ch;
      i += 1;
    }
    result += quasi;
  };

  while (i < len) {
    const ch = code[i];

    // Line comments
    if (ch === "/" && code[i + 1] === "/") {
      const nl = code.indexOf("\n", i + 2);
      const end = nl === -1 ? len : nl + 1;
      result += code.slice(i, end);
      i = end;
      continue;
    }
    // Block comments
    if (ch === "/" && code[i + 1] === "*") {
      const close = code.indexOf("*/", i + 2);
      const end = close === -1 ? len : close + 2;
      result += code.slice(i, end);
      i = end;
      continue;
    }
    // Single or double quoted strings
    if (ch === "'" || ch === "\"") {
      const quote = ch;
      result += ch;
      i += 1;
      while (i < len) {
        const s = code[i];
        result += s;
        i += 1;
        if (s === "\\" && i < len) {
          result += code[i];
          i += 1;
        } else if (s === quote) {
          break;
        }
      }
      continue;
    }
    // Start of template literal
    if (ch === "`") {
      result += "`";
      i += 1;
      preStateStack.push(false);
      scanTemplateQuasi();
      continue;
    }
    // Track braces inside ${...} expressions
    if (exprBraceStack.length > 0) {
      if (ch === "{") {
        exprBraceStack[exprBraceStack.length - 1] += 1;
      } else if (ch === "}") {
        if (exprBraceStack[exprBraceStack.length - 1] === 0) {
          exprBraceStack.pop();
          result += "}";
          i += 1;
          scanTemplateQuasi();
          continue;
        }
        exprBraceStack[exprBraceStack.length - 1] -= 1;
      }
    }

    result += ch;
    i += 1;
  }

  return result;
}

function minifyHtmlTemplatesPlugin(): Plugin {
  return {
    name: "voicepi-minify-html-templates",
    apply: "build",
    transform(code, id) {
      if (!id.endsWith("/src/lib/render.ts") && !id.endsWith("/src/lib/app-controller.ts")) {
        return undefined;
      }
      return {
        code: minifyTemplateLiterals(code),
        map: null
      };
    }
  };
}

export default defineConfig(async () => {
  const entries = await loadChangelogEntries("../docs/changelogs");
  return {
    plugins: [voicePiChangelogsPlugin(entries), minifyHtmlTemplatesPlugin()],
    build: {
      modulePreload: {
        polyfill: false
      }
    },
    test: {
      environment: "node",
      include: ["src/**/*.test.ts"]
    }
  };
});
