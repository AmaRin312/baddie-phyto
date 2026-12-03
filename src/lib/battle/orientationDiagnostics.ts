import type { PlayerState } from "@/types/battle";

export function orientationDiagnosticsEnabled() {
  if (typeof window === "undefined") return false;
  const setting = new URLSearchParams(window.location.search).get("orientationDebug");
  try {
    if (setting === "0") {
      window.sessionStorage.removeItem("battle-orientation-debug");
      return false;
    }
    if (setting === "1") {
      window.sessionStorage.setItem("battle-orientation-debug", "1");
      return true;
    }
    return window.sessionStorage.getItem("battle-orientation-debug") === "1";
  } catch {
    return setting === "1";
  }
}

const diagnosticRecords: string[] = [];
export const ORIENTATION_DIAGNOSTIC_EVENT = "battle-orientation-diagnostic";
export function getOrientationDiagnosticRecords() {
  return [...diagnosticRecords];
}
export function recordOrientationDiagnostic(stage: string, detail: Record<string, unknown> = {}) {
  if (!orientationDiagnosticsEnabled()) return;
  const record = { stage, observedAt: new Date().toISOString(), ...detail };
  diagnosticRecords.push(JSON.stringify(record));
  if (diagnosticRecords.length > 100) diagnosticRecords.splice(0, diagnosticRecords.length - 100);
  console.info("[battle-orientation]", record);
  queueMicrotask(() => window.dispatchEvent(new Event(ORIENTATION_DIAGNOSTIC_EVENT)));
}
export function traceOrientation(stage: string, state: PlayerState, detail: Record<string, unknown> = {}) {
  recordOrientationDiagnostic(stage, { ...state.orientationTrace, ...detail });
}

export function stampOrientationChange(previous: PlayerState, next: PlayerState) {
  if (!orientationDiagnosticsEnabled()) return next;
  const previousCards = new Map(Object.values(previous.zones).flatMap((zone) =>
    zone.cards.map((card) => [card.instanceId, card] as const)
  ));
  const changed = Object.values(next.zones).flatMap((zone) => zone.cards)
    .filter((card) => {
      const before = previousCards.get(card.instanceId);
      return before && (before.meta.isRested === true) !== (card.meta.isRested === true);
    })
    .map((card) => ({ instanceId: card.instanceId, rested: card.meta.isRested === true }));
  if (changed.length === 0) return next;
  const stamped = {
    ...next,
    orientationTrace: {
      operationId: crypto.randomUUID(),
      operatedAt: new Date().toISOString(),
      cards: changed
    }
  };
  traceOrientation("operation", stamped);
  return stamped;
}
