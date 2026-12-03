"use client";

import { memo, useState } from "react";
import { CardViewer } from "@/components/cards/CardViewer";
import { BoardCard } from "@/components/cards/BoardCard";
import { BattleCompositeCardView } from "@/components/battle/BattleCompositeCardView";
import { SoulCardList } from "@/components/battle/SoulCardList";
import {
  canDragBattleCard,
  canDropMultipleCards,
  canDropMultipleSoulCards,
  canDropSingleCard,
  canDropSingleSoulCard
} from "@/lib/battle/battleActions";
import { findCompositeGroupCardsInBattleState } from "@/lib/battle/compositeCards";
import { setBattleCardDragImage } from "@/lib/battle/setBattleCardDragImage";
import type { MouseEvent } from "react";
import type {
  BattleCard,
  BattleDropInput,
  BattleState,
  BattleZoneId
} from "@/types/battle";
import type { CardImageRecord, CardRecord } from "@/types/baddiePhyto";

type BattleSidebarProps = {
  battleState: BattleState;
  activeCard: BattleCard | null;
  activeCardPlayerId?: "self" | "opponent";
  soulListPosition?: { left: number; top: number } | null;
  soulListParentCard?: BattleCard | null;
  soulListPlayerId?: "self" | "opponent";
  viewerCards: BattleCard[];
  cardMap: Map<string, CardRecord>;
  imagesByCard: Map<string, CardImageRecord[]>;
  sleeveImageUrls?: Partial<Record<"self" | "opponent", string | null>>;
  draggedCard: BattleCard | null;
  draggedInstanceCount: number;
  draggedSoulCard: BattleCard | null;
  draggedSoulInstanceCount: number;
  selectedInstanceIds: ReadonlySet<string>;
  selectedSoulInstanceIds: ReadonlySet<string>;
  viewerPinned: boolean;
  onCloseViewer: (instanceId: string) => void;
  onSelectCard: (
    card: BattleCard,
    input?: { shiftKey?: boolean; playerId?: "self" | "opponent" }
  ) => void;
  onToggleViewerPin: () => void;
  onContextMenuCard: (
    card: BattleCard,
    event: MouseEvent<HTMLButtonElement>,
    playerId: "self" | "opponent"
  ) => void;
  onSelectSoulCard: (
    parentCard: BattleCard,
    soulCard: BattleCard,
    input?: { shiftKey?: boolean }
  ) => void;
  onDragStartCard: (card: BattleCard, playerId: "self" | "opponent") => void;
  onDragEndCard: () => void;
  onDragStartSoulCard: (parentCard: BattleCard, soulCard: BattleCard, instanceIds?: string[]) => void;
  onDragEndSoulCard: () => void;
  onContextMenuSoulCard: (
    parentCard: BattleCard,
    soulCard: BattleCard,
    event: MouseEvent<HTMLButtonElement>
  ) => void;
  onDoubleClickFaceDownSoul: (parentCard: BattleCard, soulCard: BattleCard, instanceIds?: string[]) => void;
  onDropCard: (zoneId: BattleZoneId, input?: BattleDropInput) => void;
};

type HandCardsProps = {
  cards: BattleCard[];
  self?: boolean;
  cardMap: Map<string, CardRecord>;
  imagesByCard: Map<string, CardImageRecord[]>;
  sleeveImageUrls?: Partial<Record<"self" | "opponent", string | null>>;
  draggedCard: BattleCard | null;
  draggedInstanceCount: number;
  draggedSoulCard: BattleCard | null;
  draggedSoulInstanceCount: number;
  onSelectCard: BattleSidebarProps["onSelectCard"];
  onContextMenuCard: BattleSidebarProps["onContextMenuCard"];
  onDragStartCard: BattleSidebarProps["onDragStartCard"];
  onDragEndCard: BattleSidebarProps["onDragEndCard"];
  onDropCard: BattleSidebarProps["onDropCard"];
  selectedInstanceIds: ReadonlySet<string>;
};

function sameImagesForCardIds(
  previous: Map<string, CardImageRecord[]>,
  next: Map<string, CardImageRecord[]>,
  cardIds: Iterable<string>
) {
  for (const cardId of cardIds) {
    if (previous.get(cardId) !== next.get(cardId)) return false;
  }
  return true;
}

const HandCards = memo(function HandCards({
  cards,
  self,
  cardMap,
  imagesByCard,
  sleeveImageUrls,
  draggedCard,
  draggedInstanceCount,
  draggedSoulCard,
  draggedSoulInstanceCount,
  selectedInstanceIds,
  onSelectCard,
  onContextMenuCard,
  onDragStartCard,
  onDragEndCard,
  onDropCard
}: HandCardsProps) {
  const canDropToHand =
    self &&
    ((draggedSoulCard != null &&
      (draggedSoulInstanceCount > 1
        ? canDropMultipleSoulCards({
            toZone: "hand",
            targetPlayerId: "self"
          })
        : canDropSingleSoulCard({
            toZone: "hand",
            targetPlayerId: "self"
          }))) ||
      (draggedCard != null &&
    (draggedInstanceCount > 1
      ? canDropMultipleCards({
          card: draggedCard,
          toZone: "hand",
          targetPlayerId: "self"
        })
      : canDropSingleCard({
          card: draggedCard,
          toZone: "hand",
          targetPlayerId: "self"
        }))));

  return (
    <div
      className={`bf-hand-row${self ? " is-self" : ""}${canDropToHand ? " is-drop-target" : ""}`}
      onDragOver={(event) => {
        if (!canDropToHand) return;
        event.preventDefault();
        event.dataTransfer.dropEffect = "move";
      }}
      onDrop={(event) => {
        if (!canDropToHand) return;
        event.preventDefault();
        onDropCard("hand");
      }}
    >
      {cards.map((battleCard, cardIndex) => {
        const card = cardMap.get(battleCard.cardId);
        if (!card && self) return null;
        const isDragging = draggedCard?.instanceId === battleCard.instanceId;
        return (
          <button
            type="button"
            className={`bf-hand-card-button${selectedInstanceIds.has(battleCard.instanceId) ? " is-selected" : ""}${isDragging ? " is-dragging" : ""}`}
            data-battle-card-instance-id={battleCard.instanceId}
            style={!self ? { zIndex: cardIndex + 1 } : undefined}
            key={battleCard.instanceId}
            draggable={
              self &&
              canDragBattleCard({
                card: battleCard,
                playerId: self ? "self" : "opponent"
              })
            }
            onDragStart={(event) => {
              event.stopPropagation();
              if (
                !self ||
                !canDragBattleCard({
                  card: battleCard,
                  playerId: self ? "self" : "opponent"
                })
              ) {
                event.preventDefault();
                return;
              }
              setBattleCardDragImage(event.currentTarget, event.dataTransfer, selectedInstanceIds);
              event.dataTransfer.effectAllowed = "move";
              event.dataTransfer.setData("text/plain", battleCard.instanceId);
              onDragStartCard(battleCard, self ? "self" : "opponent");
            }}
            onDragEnd={onDragEndCard}
            onDragOver={(event) => {
              if (!self) return;
              event.preventDefault();
              event.stopPropagation();
              event.dataTransfer.dropEffect = "move";
            }}
            onDrop={(event) => {
              if (!self) return;
              event.preventDefault();
              event.stopPropagation();
              onDropCard("hand");
            }}
            onClick={(event) => {
              event.stopPropagation();
              onSelectCard(battleCard, {
                shiftKey: event.shiftKey,
                playerId: self ? "self" : "opponent"
              });
            }}
            onContextMenu={(event) =>
              onContextMenuCard(battleCard, event, self ? "self" : "opponent")
            }
          >
            <BoardCard
              card={!self && battleCard.visibility !== "public" ? null : card ?? null}
              images={card ? imagesByCard.get(card.id) ?? [] : []}
              selectedImageId={battleCard.selectedImageId}
              isPublic={self || battleCard.visibility === "public"}
              variant="board"
              forcePortraitZoomPercent={self ? 140 : undefined}
              sleeveImageUrl={
                self ? sleeveImageUrls?.self ?? null : sleeveImageUrls?.opponent ?? null
              }
            />
          </button>
        );
      })}
      {cards.length === 0 && <p className="bf-hand-empty">{"0\u679a"}</p>}
    </div>
  );
}, (previous, next) => {
  for (const key of Object.keys(previous) as Array<keyof HandCardsProps>) {
    if (key === "imagesByCard") continue;
    if (!Object.is(previous[key], next[key])) return false;
  }
  return sameImagesForCardIds(
    previous.imagesByCard,
    next.imagesByCard,
    previous.cards.map((card) => card.cardId)
  );
});

function collectSidebarImageCardIds(props: BattleSidebarProps) {
  const cardIds = new Set<string>();
  const addCard = (card: BattleCard) => {
    cardIds.add(card.cardId);
    card.soul.forEach(addCard);
  };

  props.battleState.players.self.zones.hand.cards.forEach(addCard);
  props.battleState.players.opponent.zones.hand.cards.forEach(addCard);
  const viewerCards = props.viewerCards.length > 0
    ? props.viewerCards.slice(0, 2)
    : props.activeCard ? [props.activeCard] : [];
  viewerCards.forEach((card) => {
    addCard(card);
    findCompositeGroupCardsInBattleState(props.battleState, card).forEach(addCard);
  });
  if (props.activeCard) addCard(props.activeCard);
  return cardIds;
}

function areBattleSidebarPropsEqual(previous: BattleSidebarProps, next: BattleSidebarProps) {
  for (const key of Object.keys(previous) as Array<keyof BattleSidebarProps>) {
    if (key === "imagesByCard") continue;
    if (!Object.is(previous[key], next[key])) return false;
  }
  return sameImagesForCardIds(
    previous.imagesByCard,
    next.imagesByCard,
    collectSidebarImageCardIds(previous)
  );
}

function BattleSidebarComponent({
  battleState,
  activeCard,
  activeCardPlayerId = "self",
  soulListPosition,
  soulListParentCard,
  soulListPlayerId,
  viewerCards,
  cardMap,
  imagesByCard,
  sleeveImageUrls,
  draggedCard,
  draggedInstanceCount,
  draggedSoulCard,
  draggedSoulInstanceCount,
  selectedInstanceIds,
  selectedSoulInstanceIds,
  viewerPinned,
  onCloseViewer,
  onSelectCard,
  onToggleViewerPin,
  onContextMenuCard,
  onSelectSoulCard,
  onDragStartCard,
  onDragEndCard,
  onDragStartSoulCard,
  onDragEndSoulCard,
  onContextMenuSoulCard,
  onDoubleClickFaceDownSoul,
  onDropCard
}: BattleSidebarProps) {
  const [viewerCount, setViewerCount] = useState<1 | 2>(2);
  const normalizedViewerCards = viewerCount === 1
    ? activeCard ? [activeCard] : viewerCards.slice(0, 1)
    : viewerCards.length > 0 ? viewerCards.slice(0, 2) : activeCard ? [activeCard] : [];

  return (
    <aside className="bf-right-panel" aria-label="対戦サイドバー">
      <section className="bf-side-panel-card">
        <h2>相手手札</h2>
        <HandCards
          cards={battleState.players.opponent.zones.hand.cards}
          cardMap={cardMap}
          imagesByCard={imagesByCard}
          sleeveImageUrls={sleeveImageUrls}
          draggedCard={draggedCard}
          draggedInstanceCount={draggedInstanceCount}
          draggedSoulCard={draggedSoulCard}
          draggedSoulInstanceCount={draggedSoulInstanceCount}
          selectedInstanceIds={selectedInstanceIds}
          onSelectCard={onSelectCard}
          onContextMenuCard={onContextMenuCard}
          onDragStartCard={onDragStartCard}
          onDragEndCard={onDragEndCard}
          onDropCard={onDropCard}
        />
      </section>

      <section className="bf-side-panel-card bf-viewer-panel">
        <div className="bf-viewer-panel-header">
          <h2>ビューアー</h2>
          <div className="bf-viewer-display-switch" role="group" aria-label="ビュアーの表示枚数">
            {([1, 2] as const).map((count) => (
              <button type="button" key={count} aria-pressed={viewerCount === count}
                onClick={(event) => { event.stopPropagation(); setViewerCount(count); }}>
                {count}枚表示
              </button>
            ))}
          </div>
          <button
            type="button"
            className={`bf-viewer-pin${viewerPinned ? " is-pinned" : ""}`}
            aria-pressed={viewerPinned}
            onClick={(event) => {
              event.stopPropagation();
              onToggleViewerPin();
            }}
          >
            📌
          </button>
        </div>
        <div className={`bf-viewer-grid${viewerCount === 1 ? " is-single-mode" : ""}`}>
          {normalizedViewerCards.length > 0 ? (
            normalizedViewerCards.map((viewerCard, viewerIndex) => {
              const viewerCardRecord = cardMap.get(viewerCard.cardId);
              const compositeCards = findCompositeGroupCardsInBattleState(
                battleState,
                viewerCard
              );
              if (!viewerCardRecord) return null;

              return (
                <div
                  className={`bf-single-viewer${viewerCardRecord.orientation === "horizontal" ? " is-landscape" : ""}`}
                  key={`${viewerCard.instanceId}-${viewerIndex}`}
                  onDoubleClick={(event) => {
                    event.stopPropagation();
                    onCloseViewer(viewerCard.instanceId);
                  }}
                >
                  {compositeCards.length > 1 ? (
                    <BattleCompositeCardView
                      cards={compositeCards}
                      cardMap={cardMap}
                      imagesByCard={imagesByCard}
                      variant="viewer"
                    />
                  ) : (
                    <CardViewer
                      card={viewerCardRecord}
                      images={imagesByCard.get(viewerCardRecord.id) ?? []}
                      selectedImageId={viewerCard.selectedImageId}
                      preserveOrientation
                      progressiveImage
                    />
                  )}
                </div>
              );
            })
          ) : (
            <p className="bf-viewer-empty">表示中のカードはありません</p>
          )}
          {viewerCount === 2 && normalizedViewerCards.length === 1 && (
            <div className="bf-single-viewer is-empty">
              <p className="bf-viewer-empty">2枚目</p>
            </div>
          )}
        </div>
        <SoulCardList
          readOnly={soulListPlayerId === "opponent"}
          parentCard={soulListParentCard ?? null}
          position={soulListPosition}
          cardMap={cardMap}
          imagesByCard={imagesByCard}
          sleeveImageUrl={sleeveImageUrls?.[soulListPlayerId ?? "self"]}
          selectedSoulInstanceIds={selectedSoulInstanceIds}
          onSelectSoulCard={onSelectSoulCard}
          onDragStartSoulCard={onDragStartSoulCard}
          onDragEndSoulCard={onDragEndSoulCard}
          onContextMenuSoulCard={onContextMenuSoulCard}
          onDoubleClickFaceDownSoul={onDoubleClickFaceDownSoul}
        />
      </section>

      <section className="bf-side-panel-card is-self-hand">
        <h2>自分手札</h2>
        <HandCards
          self
          cards={battleState.players.self.zones.hand.cards}
          cardMap={cardMap}
          imagesByCard={imagesByCard}
          draggedCard={draggedCard}
          draggedInstanceCount={draggedInstanceCount}
          draggedSoulCard={draggedSoulCard}
          draggedSoulInstanceCount={draggedSoulInstanceCount}
          selectedInstanceIds={selectedInstanceIds}
          onSelectCard={onSelectCard}
          onContextMenuCard={onContextMenuCard}
          onDragStartCard={onDragStartCard}
          onDragEndCard={onDragEndCard}
          onDropCard={onDropCard}
        />
      </section>
    </aside>
  );
}

export const BattleSidebar = memo(BattleSidebarComponent, areBattleSidebarPropsEqual);
