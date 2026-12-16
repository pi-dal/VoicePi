/// <reference types="vite/client" />

interface CompactChangelogEntry {
  version: string;
  title?: string;
  summary?: string;
  sections?: import("./types").ChangelogSection[];
}

declare module "virtual:voicepi-changelogs-bootstrap" {
  const entries: CompactChangelogEntry[];
  export default entries;
}

declare module "virtual:voicepi-changelogs-archive-url" {
  const archiveUrl: string;
  export default archiveUrl;
}
