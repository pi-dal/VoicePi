import {
  renderApp,
  renderInstallPanelContent,
  renderReleasePanelContent,
  renderReleaseRailList,
  resolveHeroSummary
} from "./render";
import { resolveHeroMaskVars } from "./hero-mask";
import { selectHighlight, selectInstallTab, selectTheme, selectVersion } from "./site-state";
import type { ChangelogEntry, HighlightId, InstallTab, SiteTheme, SiteState } from "../types";

export interface StartAppOptions {
  loadArchiveEntries?: () => Promise<ChangelogEntry[]>;
}

export interface AppController {
  root: HTMLElement;
  contentLayer: HTMLDivElement;
  state: SiteState;
  cleanupAtmosphere: (() => void) | undefined;
  cleanupHeroMask: (() => void) | undefined;
  cleanupOutsideClick: (() => void) | undefined;
  pendingOutsideClickTimeout: ReturnType<typeof setTimeout> | undefined;
  loadArchiveEntries: (() => Promise<ChangelogEntry[]>) | undefined;
  archiveLoadPromise: Promise<void> | undefined;
  archiveLoaded: boolean;
}

const copyResetTimers = new WeakMap<HTMLButtonElement, ReturnType<typeof setTimeout>>();

export function startApp(
  root: HTMLElement,
  initialState: SiteState,
  options: StartAppOptions = {}
): AppController {
  // Stable background container — inserted once, never replaced
  const backgroundLayer = document.createElement("div");
  backgroundLayer.setAttribute("aria-hidden", "true");
  backgroundLayer.style.cssText = "position:fixed;inset:0;pointer-events:none;z-index:0;overflow:hidden;";
  const themeParticles = Array.from(
    { length: 12 },
    (_, index) => `<span class="theme-particle theme-particle-${index + 1}"></span>`
  ).join("");
  backgroundLayer.innerHTML =
    `<canvas class="atmosphere-canvas" data-atmosphere></canvas>
    <div class="beam-layer"></div>
    <div class="theme-celestial-layer">
      <span class="theme-celestial theme-celestial-halo"></span>
      <span class="theme-celestial theme-celestial-core"></span>
      <span class="theme-celestial theme-celestial-mask"></span>
      <span class="theme-celestial theme-celestial-glint"></span>
    </div>
    <div class="theme-atmosphere">${themeParticles}</div>`;

  // Content layer — rendered once on startup, then patched in-place on interactions
  const contentLayer = document.createElement("div");
  contentLayer.style.cssText = "position:relative;z-index:1;";

  root.appendChild(backgroundLayer);
  root.appendChild(contentLayer);

  const controller: AppController = {
    root,
    contentLayer,
    state: initialState,
    cleanupAtmosphere: undefined,
    cleanupHeroMask: undefined,
    cleanupOutsideClick: undefined,
    pendingOutsideClickTimeout: undefined,
    loadArchiveEntries: options.loadArchiveEntries,
    archiveLoadPromise: undefined,
    archiveLoaded: initialState.entries.every((entry) => entry.sections.length > 0)
  };

  renderInitial(controller);
  controller.cleanupAtmosphere = mountAtmosphere(controller.state.theme);
  attachEventDelegation(controller);
  return controller;
}

function renderInitial(controller: AppController): void {
  document.body.dataset.theme = controller.state.theme;
  document.documentElement.style.colorScheme = controller.state.theme === "moon" ? "dark" : "light";

  controller.contentLayer.innerHTML = renderApp(controller.state);
  attachInstallDialogOutsideClick(controller);
  controller.cleanupHeroMask?.();
  controller.cleanupHeroMask = mountHeroAtmosphereMask();
}

function patchTheme(controller: AppController, theme: SiteTheme): void {
  document.body.dataset.theme = theme;
  document.documentElement.style.colorScheme = theme === "moon" ? "dark" : "light";

  const themeChips = controller.contentLayer.querySelectorAll<HTMLButtonElement>("[data-theme]") ?? [];
  for (const chip of themeChips) {
    const isActive = chip.dataset.theme === theme;
    chip.classList.toggle?.("is-active", isActive);
    chip.setAttribute("aria-selected", String(isActive));
  }

  const summary = controller.contentLayer.querySelector<HTMLElement>(".hero-summary");
  if (summary) {
    summary.textContent = resolveHeroSummary(theme);
  }

  const scene = controller.contentLayer.querySelector<HTMLElement>(".hero-scene");
  if (scene) {
    scene.dataset.sceneTheme = theme;
  }

  controller.cleanupAtmosphere?.();
  controller.cleanupAtmosphere = mountAtmosphere(theme);
}

function patchInstallDialog(controller: AppController): void {
  const panel = controller.contentLayer.querySelector<HTMLElement>(".install-panel");
  if (panel) {
    panel.innerHTML = renderInstallPanelContent(controller.state);
  }

  controller.cleanupOutsideClick?.();
  controller.cleanupOutsideClick = undefined;
  if (controller.pendingOutsideClickTimeout !== undefined) {
    clearTimeout(controller.pendingOutsideClickTimeout);
    controller.pendingOutsideClickTimeout = undefined;
  }
  attachInstallDialogOutsideClick(controller);
}

function patchHighlight(controller: AppController): void {
  const activeHighlight = controller.state.activeHighlight;

  const links = controller.contentLayer.querySelectorAll<HTMLAnchorElement>("[data-highlight-link]") ?? [];
  for (const link of links) {
    link.classList.toggle?.("is-active", link.dataset.highlightLink === activeHighlight);
  }

  const frames = controller.contentLayer.querySelectorAll<HTMLElement>("[data-highlight-frame]") ?? [];
  for (const frame of frames) {
    frame.classList.toggle?.("is-active", frame.dataset.highlightFrame === activeHighlight);
  }
}

function patchChangelog(controller: AppController): void {
  const changelogSection = controller.contentLayer.querySelector<HTMLElement>(".changelog");
  if (!changelogSection) {
    return;
  }

  const railList = changelogSection.querySelector<HTMLElement>(".release-rail-list");
  if (railList) {
    const previousScrollTop = railList.scrollTop;
    railList.innerHTML = renderReleaseRailList(controller.state);
    railList.scrollTop = previousScrollTop;
  }

  const activeEntry =
    controller.state.entries.find((entry) => entry.version === controller.state.activeVersion)
    ?? controller.state.entries[0];

  const panel = changelogSection.querySelector<HTMLElement>(".release-panel");
  if (panel && activeEntry) {
    panel.innerHTML = renderReleasePanelContent(activeEntry);
    const panelScroll = panel.querySelector<HTMLElement>(".release-panel-scroll");
    if (panelScroll) {
      panelScroll.scrollTop = 0;
    }
  }
}

function ensureArchiveLoaded(controller: AppController): Promise<void> {
  if (controller.archiveLoaded || !controller.loadArchiveEntries) {
    return Promise.resolve();
  }
  if (controller.archiveLoadPromise) {
    return controller.archiveLoadPromise;
  }

  const loader = controller.loadArchiveEntries;
  controller.archiveLoadPromise = loader()
    .then((archivedEntries) => {
      const byVersion = new Map(archivedEntries.map((entry) => [entry.version, entry]));
      const mergedEntries = controller.state.entries.map((entry) => {
        if (entry.sections.length > 0) {
          return entry;
        }
        return byVersion.get(entry.version) ?? entry;
      });
      controller.state = {
        ...controller.state,
        entries: mergedEntries
      };
      controller.archiveLoaded = true;
      patchChangelog(controller);
    })
    .catch(() => {
      controller.archiveLoadPromise = undefined;
    });

  return controller.archiveLoadPromise;
}

function handleVersionSelect(controller: AppController, version: string): void {
  if (!version || version === controller.state.activeVersion) {
    return;
  }
  controller.state = selectVersion(controller.state, version);
  patchChangelog(controller);

  const activeEntry = controller.state.entries.find((entry) => entry.version === version);
  if (activeEntry && activeEntry.sections.length === 0) {
    void ensureArchiveLoaded(controller);
  }
}

function handleHighlightSelect(controller: AppController, highlightId: HighlightId | undefined): void {
  if (!highlightId || highlightId === controller.state.activeHighlight) {
    return;
  }
  controller.state = selectHighlight(controller.state, highlightId);
  patchHighlight(controller);
}

function attachEventDelegation(controller: AppController): void {
  // Prefetch historical changelog chunk when the user hovers over the version rail
  controller.root.addEventListener("pointerover", (event) => {
    if (controller.archiveLoaded || !controller.loadArchiveEntries) {
      return;
    }
    const target = event.target as HTMLElement | null;
    if (target?.closest?.(".release-rail")) {
      void ensureArchiveLoaded(controller);
    }
  });

  controller.root.addEventListener("click", (event) => {
    const target = event.target as HTMLElement;

    const themeButton = target.closest<HTMLButtonElement>("[data-theme]");
    if (themeButton) {
      const newTheme = themeButton.dataset.theme as SiteTheme;
      if (newTheme !== controller.state.theme) {
        controller.state = selectTheme(controller.state, newTheme);
        patchTheme(controller, newTheme);
      }
      return;
    }

    const installTabButton = target.closest<HTMLButtonElement>("[data-install-tab]");
    if (installTabButton) {
      controller.state = selectInstallTab(controller.state, installTabButton.dataset.installTab as InstallTab);
      patchInstallDialog(controller);
      return;
    }

    const versionButton = target.closest<HTMLButtonElement>("[data-version]");
    if (versionButton) {
      handleVersionSelect(controller, versionButton.dataset.version ?? "");
      return;
    }

    const copyButton = target.closest<HTMLButtonElement>("[data-copy]");
    if (copyButton) {
      void handleCopyButton(copyButton);
      return;
    }

    const highlightLink = target.closest<HTMLAnchorElement>("[data-highlight-link]");
    if (highlightLink) {
      event.preventDefault();
      handleHighlightSelect(controller, highlightLink.dataset.highlightLink as HighlightId | undefined);
      return;
    }
  });
}

function attachInstallDialogOutsideClick(controller: AppController): void {
  if (controller.state.installDialogStage !== "followup") {
    controller.cleanupOutsideClick = undefined;
    return;
  }

  controller.pendingOutsideClickTimeout = setTimeout(() => {
    controller.pendingOutsideClickTimeout = undefined;
    const handleOutsideClick = (e: MouseEvent) => {
      const panel = controller.root.querySelector(".install-panel");
      const isInsidePanel = panel?.contains(e.target as Node);
      const isCopyButton = (e.target as Element)?.closest("[data-copy]");

      if (!isInsidePanel && !isCopyButton) {
        controller.state = { ...controller.state, installDialogStage: "prompt" };
        patchInstallDialog(controller);
      }
    };

    document.addEventListener("click", handleOutsideClick);

    controller.cleanupOutsideClick = () => {
      document.removeEventListener("click", handleOutsideClick);
    };
  }, 0);
}

async function handleCopyButton(button: HTMLButtonElement): Promise<void> {
  const text = button.dataset.copy ?? "";
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    return;
  }

  const original = button.dataset.originalLabel ?? button.textContent ?? "Copy Command";
  button.dataset.originalLabel = original;
  button.textContent = "Copied";

  const previousTimer = copyResetTimers.get(button);
  if (previousTimer !== undefined) {
    clearTimeout(previousTimer);
  }

  const resetTimer = setTimeout(() => {
    copyResetTimers.delete(button);
    if (button.isConnected !== false) {
      button.textContent = original;
    }
  }, 1400);
  copyResetTimers.set(button, resetTimer);
}

// ─── Atmosphere and hero mask ─────────────────────────────────────────────

function createOrbSprite(radius: number, color: string): HTMLCanvasElement | null {
  const size = Math.ceil(radius * 2);
  const sprite = document.createElement("canvas");
  sprite.width = size;
  sprite.height = size;
  const spriteCtx = sprite.getContext("2d");
  if (!spriteCtx) {
    return null;
  }
  const gradient = spriteCtx.createRadialGradient(radius, radius, 0, radius, radius, radius);
  gradient.addColorStop(0, color);
  gradient.addColorStop(1, "rgba(0, 0, 0, 0)");
  spriteCtx.fillStyle = gradient;
  spriteCtx.fillRect(0, 0, size, size);
  return sprite;
}

export function mountAtmosphere(theme: SiteTheme): () => void {
  const canvas = document.querySelector<HTMLCanvasElement>("[data-atmosphere]");

  if (!canvas) {
    return () => undefined;
  }

  const context = canvas.getContext("2d", { alpha: false });
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  if (!context) {
    return () => undefined;
  }

  const palette = theme === "sunny"
    ? {
        background: "#f6eddd",
        shadow: "rgba(168, 110, 22, 0.12)",
        orbs: ["rgba(255, 209, 128, 0.55)", "rgba(242, 171, 55, 0.36)", "rgba(255, 247, 226, 0.92)"]
      }
    : {
        background: "#07111c",
        shadow: "rgba(2, 8, 18, 0.44)",
        orbs: ["rgba(121, 153, 255, 0.3)", "rgba(187, 217, 255, 0.16)", "rgba(9, 19, 36, 0.96)"]
      };

  const particles = Array.from({ length: theme === "sunny" ? 5 : 6 }, (_, index) => {
    const radius = theme === "sunny" ? 160 + index * 34 : 140 + index * 26;
    const color = palette.orbs[index % palette.orbs.length];
    return {
      x: theme === "sunny" ? 0.12 + index * 0.18 : 0.08 + index * 0.16,
      y: 0.14 + (index % 3) * 0.22,
      radius,
      driftX: radius * (0.00016 + index * 0.00005) * 1100,
      driftY: radius * (0.00016 + index * 0.00005) * 960,
      speed: 0.00011 + index * 0.00003,
      phaseOffset: index * 1.4,
      color,
      sprite: createOrbSprite(radius, color)
    };
  });

  let frame = 0;
  let animationFrame = 0;
  let lastDrawTime = 0;
  let viewportWidth = 0;
  let viewportHeight = 0;
  let washGradient: CanvasGradient | null = null;
  const minFrameIntervalMs = 42; // ~24fps is visually identical for ultra-slow ambient drift

  const renderFrame = (advanceFrame: boolean) => {
    if (advanceFrame) {
      frame += 1;
    }
    context.fillStyle = palette.background;
    context.fillRect(0, 0, viewportWidth, viewportHeight);

    if (washGradient) {
      context.fillStyle = washGradient;
      context.fillRect(0, 0, viewportWidth, viewportHeight);
    }

    for (let index = 0; index < particles.length; index += 1) {
      const particle = particles[index];
      const angle = frame * particle.speed + particle.phaseOffset;
      const x = viewportWidth * particle.x + Math.cos(angle) * particle.driftX;
      const y = viewportHeight * particle.y + Math.sin(angle * 1.14) * particle.driftY;

      if (particle.sprite) {
        context.drawImage(particle.sprite, x - particle.radius, y - particle.radius);
      } else {
        const gradient = context.createRadialGradient(x, y, 0, x, y, particle.radius);
        gradient.addColorStop(0, particle.color);
        gradient.addColorStop(1, "rgba(0, 0, 0, 0)");
        context.fillStyle = gradient;
        context.beginPath();
        context.arc(x, y, particle.radius, 0, Math.PI * 2);
        context.fill();
      }
    }
  };

  const resize = (redraw: boolean) => {
    const ratio = Math.min(window.devicePixelRatio || 1, 1.5);
    viewportWidth = window.innerWidth;
    viewportHeight = window.innerHeight;
    canvas.width = Math.floor(viewportWidth * ratio);
    canvas.height = Math.floor(viewportHeight * ratio);
    canvas.style.width = `${viewportWidth}px`;
    canvas.style.height = `${viewportHeight}px`;
    context.setTransform(ratio, 0, 0, ratio, 0, 0);

    const wash = context.createLinearGradient(0, 0, viewportWidth, viewportHeight);
    wash.addColorStop(0, palette.shadow);
    wash.addColorStop(0.4, "rgba(0, 0, 0, 0)");
    wash.addColorStop(1, palette.shadow);
    washGradient = wash;

    if (redraw) {
      renderFrame(false);
    }
  };

  let resizeFrame = 0;
  const onResize = () => {
    if (resizeFrame !== 0) {
      return;
    }
    resizeFrame = window.requestAnimationFrame(() => {
      resizeFrame = 0;
      resize(true);
    });
  };

  const scheduleNext = () => {
    if (reducedMotion || document.hidden) {
      animationFrame = 0;
      return;
    }
    animationFrame = window.requestAnimationFrame(draw);
  };

  const draw = (timestamp = 0) => {
    if (document.hidden) {
      animationFrame = 0;
      return;
    }
    if (lastDrawTime === 0 || timestamp === 0 || timestamp - lastDrawTime >= minFrameIntervalMs) {
      lastDrawTime = timestamp;
      renderFrame(true);
    }
    scheduleNext();
  };

  const onVisibilityChange = () => {
    if (document.hidden) {
      window.cancelAnimationFrame(animationFrame);
      animationFrame = 0;
    } else if (!reducedMotion && animationFrame === 0) {
      lastDrawTime = 0;
      animationFrame = window.requestAnimationFrame(draw);
    }
  };

  resize(false);
  renderFrame(true);
  scheduleNext();
  window.addEventListener("resize", onResize);
  document.addEventListener("visibilitychange", onVisibilityChange);

  return () => {
    window.removeEventListener("resize", onResize);
    document.removeEventListener("visibilitychange", onVisibilityChange);
    window.cancelAnimationFrame(animationFrame);
    window.cancelAnimationFrame(resizeFrame);
  };
}

export function mountHeroAtmosphereMask(): () => void {
  const hero = document.querySelector<HTMLElement>(".hero");
  const atmosphere = document.querySelector<HTMLElement>(".theme-atmosphere");

  if (!hero || !atmosphere) {
    return () => undefined;
  }

  let animationFrame = 0;

  const syncMask = () => {
    const rect = hero.getBoundingClientRect();
    const vars = resolveHeroMaskVars(rect, window.innerWidth, window.innerHeight);

    atmosphere.classList.add("has-hero-cutout");
    atmosphere.style.setProperty("--hero-cutout-left", vars.left);
    atmosphere.style.setProperty("--hero-cutout-right", vars.right);
    atmosphere.style.setProperty("--hero-cutout-top", vars.top);
    atmosphere.style.setProperty("--hero-cutout-bottom", vars.bottom);
  };

  const scheduleSync = () => {
    window.cancelAnimationFrame(animationFrame);
    animationFrame = window.requestAnimationFrame(syncMask);
  };

  const resizeObserver = new ResizeObserver(scheduleSync);
  resizeObserver.observe(hero);
  window.addEventListener("resize", scheduleSync);

  scheduleSync();

  return () => {
    resizeObserver.disconnect();
    window.removeEventListener("resize", scheduleSync);
    window.cancelAnimationFrame(animationFrame);
    atmosphere.classList.remove("has-hero-cutout");
    atmosphere.style.removeProperty("--hero-cutout-left");
    atmosphere.style.removeProperty("--hero-cutout-right");
    atmosphere.style.removeProperty("--hero-cutout-top");
    atmosphere.style.removeProperty("--hero-cutout-bottom");
  };
}
