import type { PlayerState } from "@/types/battle";

export function orientationDiagnosticsEnabled() {
  return typeof window !== "undefined" &&
    new URLSearchParams(window.location.search).get("orientationDebug") === "1";
}

export function traceOrientation(stage: string, state: PlayerState, detail: Record<string, unknown> = {}) {
  if (!orientationDiagnosticsEnabled() || !state.orientationTrace) return;
  console.info("[battle-orientation]", {
    stage,
    ...state.orientationTrace,
    observedAt: new Date().toISOString(),
    ...detail
  });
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
