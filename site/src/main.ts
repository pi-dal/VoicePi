import "./styles.css";

import bootstrapEntries from "virtual:voicepi-changelogs-bootstrap";
import archiveUrl from "virtual:voicepi-changelogs-archive-url";
import { createSiteState } from "./lib/site-state";
import { startApp } from "./lib/app-controller";
import type { ChangelogEntry, ChangelogSection, SiteTheme } from "./types";

interface RawChangelogEntry {
  version: string;
  title?: string;
  summary?: string;
  sections?: ChangelogSection[];
}

function hydrateEntries(raw: RawChangelogEntry[]): ChangelogEntry[] {
  return raw.map((entry) => ({
    slug: `v${entry.version}`,
    version: entry.version,
    title: entry.title ?? `VoicePi v${entry.version}`,
    summary: entry.summary,
    sections: entry.sections ?? []
  }));
}

const app = document.querySelector<HTMLDivElement>("#app");

if (!app) {
  throw new Error("Expected #app root element.");
}

const initialTheme: SiteTheme = window.matchMedia("(prefers-color-scheme: dark)").matches ? "moon" : "sunny";

const initialState = createSiteState(hydrateEntries(bootstrapEntries), initialTheme);

startApp(app, initialState, {
  loadArchiveEntries: async () => {
    const response = await fetch(archiveUrl);
    if (!response.ok) {
      throw new Error(`Failed to load changelog archive (${response.status}).`);
    }
    return hydrateEntries((await response.json()) as RawChangelogEntry[]);
  }
});
