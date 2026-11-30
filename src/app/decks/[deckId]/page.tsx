"use client";

import { useCallback, useDeferredValue, useEffect, useMemo, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { CardViewer } from "@/components/cards/CardViewer";
import { DeckCardSearchPanel } from "@/components/decks/DeckCardSearchPanel";
import { AppCard } from "@/components/common/card/AppCard";
import { Button } from "@/components/common/button";
import { AppShell } from "@/components/common/layout/AppShell";
import { BackButton } from "@/components/common/navigation/BackButton";
import { getOrCreateProfile } from "@/lib/auth/getOrCreateProfile";
import { loadCardsByIds } from "@/lib/cards/cardActions";
import { loadCardAbilityBehaviorKeyMap } from "@/lib/cards/cardAbilityActions";
import {
  deleteDeck,
  createDraftDeck,
  copyDeck,
  loadDeck,
  loadDeckCards,
  setDeckCard,
  updateDeckSettings
} from "@/lib/decks/deckActions";
import { loadFlagsLite } from "@/lib/flags/flagActions";
import { compareDeckCardsFixed } from "@/lib/decks/deckCardOrder";
import { loadCardImagesByCardIds } from "@/lib/storage/cardImageStorage";
import {
  getPublicSupplyImageUrl,
  loadBattleSupplies,
  loadSiteSupplySettings
} from "@/lib/supplies/supplyActions";
import {
  DECK_ERA_FILTER_STORAGE_KEY,
  EMPTY_DECK_CARD_SEARCH_FILTERS,
  loadDeckCardSearchOptions,
  resolveDeckSearchWorlds,
  searchDeckCards,
  type DeckCardSearchFilters,
  type DeckCardSpecialFlagKey,
  type DeckCardSetOption
} from "@/lib/decks/deckCardSearch";
import {
  areDeckCardDraftsEqual,
  createDeckCardDraftMap,
  createDeckCardDrafts,
  reorderDeckCardDrafts,
  setDeckCardDraftImage,
  setDeckCardDraftQuantity,
  type DeckCardDraft
} from "@/lib/decks/deckEditorState";
import {
  DECK_ERA_OPTIONS,
  DECK_VISIBILITY_OPTIONS,
  getCardTypeLabel,
  type BattleSupplyRecord,
  type DeckEraKey,
  type CardImageRecord,
  type CardRecord,
  type DeckCardRecord,
  type DeckRecord,
  type DeckVisibility,
  type FlagRecord
} from "@/types/baddiePhyto";

type DeckDetailPageProps = { params: Promise<{ deckId: string }> };

type DetailImageContext = "deck" | "flag" | "buddy";
const DECK_CARD_DRAG_TYPE = "application/x-baddie-deck-card";

function getFlagName(flag?: FlagRecord | null, card?: CardRecord | null) {
  return flag?.name || card?.name || "未選択";
}

function getHyakuganHalfRole(
  card?: CardRecord | null,
  abilityMap?: Map<string, string[]>
): "heaven" | "earth" | null {
  const behaviorKeys = abilityMap?.get(card?.id ?? "") ?? [];
  if (behaviorKeys.includes("ten_no_hanshin_composite")) return "heaven";
  if (behaviorKeys.includes("chi_no_hanshin_composite")) return "earth";
  const text = `${card?.name ?? ""} ${card?.card_text ?? ""}`
    .normalize("NFKC")
    .replace(/[\s・･]/gu, "");
  if (text.includes("天の半身")) return "heaven";
  if (text.includes("地の半身")) return "earth";
  return null;
}

function isHyakuganYamigedoCard(card?: CardRecord | null) {
  return card?.name.normalize("NFKC").replace(/[\s・･]/gu, "").includes("ヒャクガンヤミゲドウ") ?? false;
}

function getFlagSearchWorlds(
  availableWorlds: string[],
  flag?: FlagRecord | null,
  card?: CardRecord | null
) {
  for (const candidates of [
    flag?.usable_worlds ?? [],
    card?.worlds ?? [],
    [flag?.name ?? "", card?.name ?? ""]
  ]) {
    const matched = resolveDeckSearchWorlds(availableWorlds, candidates);
    if (matched.length > 0) return matched;
  }
  return [];
}

function getFlagSearchSpecialFlags(
  flag?: FlagRecord | null,
  card?: CardRecord | null
): DeckCardSpecialFlagKey[] {
  const isDragonEinFlag = [flag?.name, card?.name].some((name) =>
    name
      ?.normalize("NFKC")
      .replace(/[\s・･]/g, "")
      .includes("ドラゴンアイン")
  );
  const isHyakkiFlag =
    flag?.name?.includes("百鬼") ||
    flag?.usable_race_keywords?.some((keyword) => keyword.includes("百鬼")) ||
    card?.is_hyakki;
  return [
    ...(isDragonEinFlag ? (["dragonEin"] as const) : []),
    ...(isHyakkiFlag ? (["hyakki"] as const) : [])
  ];
}

function getFlagSearchRaceKeywords(flag?: FlagRecord | null, card?: CardRecord | null) {
  const hasSpecialFlagRaceCondition = getFlagSearchSpecialFlags(flag, card).some(
    (specialFlag) => specialFlag === "dragonEin" || specialFlag === "hyakki"
  );
  return hasSpecialFlagRaceCondition ? [] : flag?.usable_race_keywords ?? [];
}

function canRunDeckCardSearch(filters: DeckCardSearchFilters) {
  return (
    filters.worlds.length > 0 ||
    filters.attributes.length > 0 ||
    filters.specialFlags.length > 0 ||
    filters.eras.length > 0
  );
}

function getDefaultDeckEra(sets: readonly DeckCardSetOption[]): DeckEraKey | "" {
  const availableEras = new Set(sets.map((set) => set.eraKey));
  try {
    const previousEra = window.localStorage.getItem(DECK_ERA_FILTER_STORAGE_KEY);
    if (
      DECK_ERA_OPTIONS.some((option) => option.value === previousEra) &&
      availableEras.has(previousEra as DeckEraKey)
    ) {
      return previousEra as DeckEraKey;
    }
  } catch {
    // Storage can be unavailable; fall back to the newest visible era.
  }
  return [...DECK_ERA_OPTIONS].reverse().find((option) => availableEras.has(option.value))?.value ?? "";
}

export default function DeckDetailPage({ params }: DeckDetailPageProps) {
  const router = useRouter();
  const [deck, setDeck] = useState<DeckRecord | null>(null);
  const [isNewDeckDraft, setIsNewDeckDraft] = useState(false);
  const [discardOnBack, setDiscardOnBack] = useState(false);
  const [discardingDraft, setDiscardingDraft] = useState(false);
  const [deckName, setDeckName] = useState("");
  const [luminize, setLuminize] = useState("");
  const [keyword, setKeyword] = useState("");
  const [selectedFlagId, setSelectedFlagId] = useState("");
  const [selectedFlagImageId, setSelectedFlagImageId] = useState("");
  const [selectedBuddyCardId, setSelectedBuddyCardId] = useState("");
  const [selectedBuddyImageId, setSelectedBuddyImageId] = useState("");
  const [selectedKeyCardId, setSelectedKeyCardId] = useState("");
  const [selectedSleeveSupplyId, setSelectedSleeveSupplyId] = useState("");
  const [selectedPlaymatSupplyId, setSelectedPlaymatSupplyId] = useState("");
  const [saveVisibilities, setSaveVisibilities] = useState<DeckVisibility[]>(["private"]);
  const deckVisibility: DeckVisibility = saveVisibilities[0] ?? "private";
  const [deckEra, setDeckEra] = useState<DeckEraKey | "">("");
  const [currentUserId, setCurrentUserId] = useState("");
  const [flags, setFlags] = useState<FlagRecord[]>([]);
  const [cards, setCards] = useState<CardRecord[]>([]);
  const [cardAbilityBehaviorMap, setCardAbilityBehaviorMap] = useState<Map<string, string[]>>(new Map());
  const [searchResults, setSearchResults] = useState<CardRecord[]>([]);
  const [searchTotalCount, setSearchTotalCount] = useState(0);
  const [searchWorlds, setSearchWorlds] = useState<string[]>([]);
  const [searchLoading, setSearchLoading] = useState(false);
  const [searchError, setSearchError] = useState("");
  const [cardSets, setCardSets] = useState<DeckCardSetOption[]>([]);
  const [images, setImages] = useState<CardImageRecord[]>([]);
  const loadedImageCardIdsRef = useRef(new Set<string>());
  const imageDeckIdRef = useRef<string | null>(null);
  const [battleSupplies, setBattleSupplies] = useState<BattleSupplyRecord[]>([]);
  const [siteDefaultSleeveSupplyId, setSiteDefaultSleeveSupplyId] = useState("");
  const [savedDeckCards, setSavedDeckCards] = useState<DeckCardRecord[]>([]);
  const [draftDeckCards, setDraftDeckCards] = useState<DeckCardDraft[]>([]);
  const [searchFilters, setSearchFilters] = useState<DeckCardSearchFilters>(
    EMPTY_DECK_CARD_SEARCH_FILTERS
  );
  const [loading, setLoading] = useState(true);
  const [savingDeck, setSavingDeck] = useState(false);
  const [detailCardId, setDetailCardId] = useState("");
  const [detailImageContext, setDetailImageContext] =
    useState<DetailImageContext>("deck");
  const [selectedSearchCardId, setSelectedSearchCardId] = useState("");
  const [searchPreviewCardId, setSearchPreviewCardId] = useState("");
  const [searchPreviewImageId, setSearchPreviewImageId] = useState("");
  const [selectedDeckCardId, setSelectedDeckCardId] = useState("");
  const [deckCardOrder, setDeckCardOrder] = useState<"free" | "fixed">("free");
  const [draggedDeckCardId, setDraggedDeckCardId] = useState<string | null>(null);
  const [draggedSearchCardId, setDraggedSearchCardId] = useState<string | null>(null);
  const [flagPickerOpen, setFlagPickerOpen] = useState(false);
  const [buddyPickerOpen, setBuddyPickerOpen] = useState(false);
  const [keyCardPickerOpen, setKeyCardPickerOpen] = useState(false);
  const [supplyPickerOpen, setSupplyPickerOpen] = useState(false);
  const [message, setMessage] = useState("");
  const [searchPage, setSearchPage] = useState(0);
  const searchResultsRef = useRef<HTMLDivElement | null>(null);
  const deckCardButtonRefs = useRef(new Map<string, HTMLButtonElement>());
  const worldPresetDeckIdRef = useRef<string | null>(null);
  const deferredSearchFilters = useDeferredValue(searchFilters);

  const reload = useCallback(async (currentDeckId: string) => {
    const [
      deckResult,
      deckCardsResult,
      flagResult,
      searchOptionsResult,
      supplyResult,
      siteSupplySettingsResult
    ] = await Promise.all([
      loadDeck(currentDeckId),
      loadDeckCards(currentDeckId),
      loadFlagsLite({ selectableOnly: true, activeOnly: true }),
      loadDeckCardSearchOptions(),
      loadBattleSupplies(),
      loadSiteSupplySettings()
    ]);

    if (
      deckResult.error ||
      deckCardsResult.error ||
      flagResult.error ||
      searchOptionsResult.error ||
      supplyResult.error ||
      !deckResult.data
    ) {
      console.error(
        deckResult.error ??
          deckCardsResult.error ??
          flagResult.error ??
          searchOptionsResult.error ??
          supplyResult.error
      );
      setMessage("デッキ情報の読み込みに失敗しました。");
      setLoading(false);
      return;
    }

    const nextDeck = deckResult.data;
    const nextDeckCards = deckCardsResult.data ?? [];
    const nextCardIds = [...new Set([
      ...nextDeckCards.map((deckCard) => deckCard.card_id),
      nextDeck.buddy_card_id,
      nextDeck.key_card_id,
      ...((flagResult.data ?? []) as FlagRecord[]).map((flag) => flag.card_id).filter(Boolean)
    ].filter(Boolean))] as string[];
    const cardResult = await loadCardsByIds(nextCardIds);
    if (cardResult.error) {
      console.error(cardResult.error);
      setMessage("デッキカード情報の読み込みに失敗しました。");
      setLoading(false);
      return;
    }
    const abilityMapResult = await loadCardAbilityBehaviorKeyMap(nextCardIds);
    setCardAbilityBehaviorMap(abilityMapResult.error ? new Map() : abilityMapResult.data);
    const nextCards = (cardResult.data ?? []) as unknown as CardRecord[];
    const nextCardMap = new Map(nextCards.map((card) => [card.id, card]));
    const nextFlags = ((flagResult.data ?? []) as FlagRecord[]).filter(
      (flag: FlagRecord) =>
        Boolean(flag.card_id) &&
        flag.is_active &&
        flag.can_be_selected_as_flag &&
        nextCardMap.get(flag.card_id ?? "")?.card_type === "flag_card" &&
        nextCardMap.get(flag.card_id ?? "")?.is_active
    );

    setDeck(nextDeck);
    setIsNewDeckDraft(false);
    setDeckName(nextDeck.name);
    setLuminize(nextDeck.luminize ?? "");
    setKeyword(nextDeck.keyword ?? "");
    setSelectedFlagId(nextDeck.flag_id ?? "");
    setSelectedFlagImageId(nextDeck.selected_flag_image_id ?? "");
    setSelectedBuddyCardId(nextDeck.buddy_card_id ?? "");
    setSelectedBuddyImageId(nextDeck.selected_buddy_image_id ?? "");
    setSelectedKeyCardId(nextDeck.key_card_id ?? "");
    const defaultSleeveId = siteSupplySettingsResult.data?.sleeve_supply_id ?? "";
    setSiteDefaultSleeveSupplyId(defaultSleeveId);
    setSelectedSleeveSupplyId(
      nextDeck.sleeve_supply_id === defaultSleeveId
        ? ""
        : nextDeck.sleeve_supply_id ?? ""
    );
    setSelectedPlaymatSupplyId(nextDeck.playmat_supply_id ?? "");
    setSaveVisibilities([nextDeck.deck_visibility ?? "private"]);
    setDeckEra(nextDeck.era_key ?? getDefaultDeckEra(searchOptionsResult.sets));
    setSavedDeckCards(nextDeckCards);
    setDraftDeckCards(createDeckCardDrafts(nextDeckCards));
    setFlags(nextFlags);
    setCards(nextCards);
    const deckFlag = nextFlags.find((flag) => flag.id === nextDeck.flag_id);
    const deckFlagCard = deckFlag?.card_id
      ? nextCardMap.get(deckFlag.card_id) ?? null
      : null;
    const requestedWorld = new URLSearchParams(window.location.search).get("world");
    setSearchFilters({
      ...EMPTY_DECK_CARD_SEARCH_FILTERS,
      worlds: nextDeck.flag_id
        ? getFlagSearchWorlds(searchOptionsResult.worlds, deckFlag, deckFlagCard)
        : resolveDeckSearchWorlds(searchOptionsResult.worlds, requestedWorld ? [requestedWorld] : []),
      specialFlags: getFlagSearchSpecialFlags(deckFlag, deckFlagCard),
      races: getFlagSearchRaceKeywords(deckFlag, deckFlagCard)
    });
    setSearchPage(0);
    setSearchResults([]);
    setBattleSupplies(supplyResult.data ?? []);
    setSearchWorlds(searchOptionsResult.worlds);
    setCardSets(searchOptionsResult.sets);
    setLoading(false);
  }, []);

  useEffect(() => {
    async function loadPage() {
      const [{ deckId: resolvedDeckId }, profile] = await Promise.all([
        params,
        getOrCreateProfile()
      ]);
      if (!profile) {
        window.location.href = "/login";
        return;
      }
      setDiscardOnBack(new URLSearchParams(window.location.search).get("draft") === "1");
      if (imageDeckIdRef.current !== resolvedDeckId) {
        imageDeckIdRef.current = resolvedDeckId;
        loadedImageCardIdsRef.current.clear();
        setImages([]);
      }
      setCurrentUserId(profile.id);
      if (resolvedDeckId === "new") {
        const [flagResult, searchOptionsResult, supplyResult, siteSupplySettingsResult] =
          await Promise.all([
            loadFlagsLite({ selectableOnly: true, activeOnly: true }),
            loadDeckCardSearchOptions(),
            loadBattleSupplies(),
            loadSiteSupplySettings()
          ]);

        if (
          flagResult.error ||
          searchOptionsResult.error ||
          supplyResult.error
        ) {
          console.error(
            flagResult.error ??
              searchOptionsResult.error ??
              supplyResult.error
          );
          setMessage("デッキ情報の読み込みに失敗しました。");
          setLoading(false);
          return;
        }

        const flagCardIds = [...new Set(
          ((flagResult.data ?? []) as FlagRecord[])
            .map((flag) => flag.card_id)
            .filter(Boolean)
        )] as string[];
        const cardResult = await loadCardsByIds(flagCardIds);
        if (cardResult.error) {
          console.error(cardResult.error);
          setMessage("フラッグ情報の読み込みに失敗しました。");
          setLoading(false);
          return;
        }
        const nextCards = (cardResult.data ?? []) as unknown as CardRecord[];
        const nextCardMap = new Map(nextCards.map((card) => [card.id, card]));
          const nextFlags = ((flagResult.data ?? []) as FlagRecord[]).filter(
            (flag: FlagRecord) =>
              Boolean(flag.card_id) &&
              flag.is_active &&
              flag.can_be_selected_as_flag &&
              nextCardMap.get(flag.card_id ?? "")?.card_type === "flag_card" &&
              nextCardMap.get(flag.card_id ?? "")?.is_active
        );
        setDeck(null);
        setIsNewDeckDraft(true);
        setDeckName("");
        setLuminize("");
        setKeyword("");
        setSelectedFlagId("");
        setSelectedFlagImageId("");
        setSelectedBuddyCardId("");
        setSelectedBuddyImageId("");
        setSelectedKeyCardId("");
        const defaultSleeveId = siteSupplySettingsResult.data?.sleeve_supply_id ?? "";
        setSiteDefaultSleeveSupplyId(defaultSleeveId);
        setSelectedSleeveSupplyId("");
        setSelectedPlaymatSupplyId("");
        setSaveVisibilities(["private"]);
        setDeckEra(getDefaultDeckEra(searchOptionsResult.sets));
        setSavedDeckCards([]);
        setDraftDeckCards([]);
        setSearchFilters(EMPTY_DECK_CARD_SEARCH_FILTERS);
        setSearchPage(0);
        setFlags(nextFlags);
        setCards(nextCards);
        setCardAbilityBehaviorMap(new Map());
        setSearchResults([]);
        setImages([]);
        setBattleSupplies(supplyResult.data ?? []);
        setSearchWorlds(searchOptionsResult.worlds);
        setCardSets(searchOptionsResult.sets);
        setLoading(false);
        return;
      }
      await reload(resolvedDeckId);
    }
    void loadPage();
  }, [params, reload]);

  const cardMap = useMemo(
    () => new Map([...cards, ...searchResults].map((card) => [card.id, card])),
    [cards, searchResults]
  );

  const savedDeckCardDrafts = useMemo(
    () => createDeckCardDrafts(savedDeckCards),
    [savedDeckCards]
  );

  const draftDeckCardMap = useMemo(
    () => createDeckCardDraftMap(draftDeckCards),
    [draftDeckCards]
  );

  const imagesByCardRef = useRef(new Map<string, CardImageRecord[]>());
  const imagesByCard = useMemo(() => {
    const map = new Map<string, CardImageRecord[]>();
    for (const image of images) {
      const cardImages = map.get(image.card_id);
      if (cardImages) cardImages.push(image);
      else map.set(image.card_id, [image]);
    }
    for (const [cardId, cardImages] of map) {
      const previousCardImages = imagesByCardRef.current.get(cardId);
      if (
        previousCardImages?.length === cardImages.length &&
        previousCardImages.every((image, index) => image === cardImages[index])
      ) {
        map.set(cardId, previousCardImages);
      }
    }
    imagesByCardRef.current = map;
    return map;
  }, [images]);

  const flagMap = useMemo(
    () => new Map(flags.map((flag) => [flag.id, flag])),
    [flags]
  );

  const selectedFlag = flagMap.get(selectedFlagId) ?? null;
  const selectedFlagCard = selectedFlag?.card_id
    ? cardMap.get(selectedFlag.card_id) ?? null
    : null;
  const effectiveSelectedBuddyCardId =
    selectedBuddyCardId && cardMap.get(selectedBuddyCardId)?.is_active
      ? selectedBuddyCardId
      : "";
  const selectedBuddyCard = effectiveSelectedBuddyCardId
    ? cardMap.get(effectiveSelectedBuddyCardId) ?? null
    : null;
  const selectedKeyCard = selectedKeyCardId && cardMap.get(selectedKeyCardId)?.is_active
    ? cardMap.get(selectedKeyCardId) ?? null
    : null;
  const selectedBuddyComposite = useMemo(() => {
    const role = getHyakuganHalfRole(selectedBuddyCard, cardAbilityBehaviorMap);
    if (!role) return null;
    const pair = draftDeckCards
      .map((draft) => cardMap.get(draft.cardId))
      .filter((card): card is CardRecord => Boolean(card?.is_active));
    const heaven = role === "heaven"
      ? selectedBuddyCard
      : pair.find((card) => getHyakuganHalfRole(card, cardAbilityBehaviorMap) === "heaven") ?? null;
    const earth = role === "earth"
      ? selectedBuddyCard
      : pair.find((card) => getHyakuganHalfRole(card, cardAbilityBehaviorMap) === "earth") ?? null;
    return heaven && earth ? { heaven, earth } : null;
  }, [cardAbilityBehaviorMap, cardMap, draftDeckCards, selectedBuddyCard]);
  const sleeveSupplies = useMemo(
    () => battleSupplies.filter((supply) => supply.supply_type === "sleeve"),
    [battleSupplies]
  );
  const playmatSupplies = useMemo(
    () => battleSupplies.filter((supply) => supply.supply_type === "playmat"),
    [battleSupplies]
  );
  const selectedDeckCard = selectedDeckCardId
    ? draftDeckCardMap.has(selectedDeckCardId)
      ? cardMap.get(selectedDeckCardId)?.is_active
        ? cardMap.get(selectedDeckCardId) ?? null
        : null
      : null
    : null;
  const selectedDeckDraft = selectedDeckCardId
    ? draftDeckCardMap.get(selectedDeckCardId)
    : undefined;
  const detailCard = cardMap.get(detailCardId) ?? null;
  const detailDeckDraft = detailCard ? draftDeckCardMap.get(detailCard.id) : undefined;
  const detailIsSelectedFlag = Boolean(
    detailCard && selectedFlagCard && detailCard.id === selectedFlagCard.id
  );
  const detailIsSelectedBuddy = Boolean(
    detailCard && effectiveSelectedBuddyCardId === detailCard.id
  );
  const preferredWorlds = useMemo(
    () => new Set([...(selectedFlag?.usable_worlds ?? []), ...(selectedFlagCard?.worlds ?? [])]),
    [selectedFlag, selectedFlagCard]
  );

  useEffect(() => {
    if (
      loading ||
      !deck ||
      searchWorlds.length === 0 ||
      worldPresetDeckIdRef.current === deck.id
    ) {
      return;
    }

    const flag = flags.find((item) => item.id === selectedFlagId);
    const flagCard = flag?.card_id ? cardMap.get(flag.card_id) : null;
    const resolvedWorlds = getFlagSearchWorlds(searchWorlds, flag, flagCard);

    // Run once per loaded deck so clearing the filter remains the user's choice.
    worldPresetDeckIdRef.current = deck.id;
    if (resolvedWorlds.length === 0) return;
    setSearchFilters((current) =>
      current.worlds.length > 0
        ? current
        : { ...current, worlds: resolvedWorlds }
    );
  }, [cardMap, deck, flags, loading, searchWorlds, selectedFlagId]);

  const buddyCandidates = useMemo(
    () =>
      draftDeckCards
        .map((draft) => cardMap.get(draft.cardId))
        .filter(
          (card): card is CardRecord =>
            card !== undefined && card.is_active && card.card_type !== "flag_card"
        ),
    [cardMap, draftDeckCards]
  );

  const filteredCards = useMemo(
    () => [...searchResults].sort(compareDeckCardsFixed),
    [searchResults]
  );
  const searchPreviewCard =
    cardMap.get(searchPreviewCardId) ??
    filteredCards.find((card) => card.id === searchPreviewCardId) ??
    filteredCards[0] ??
    null;
  const searchPreviewImages = searchPreviewCard
    ? imagesByCard.get(searchPreviewCard.id) ?? []
    : [];
  const activeSearchPreviewImageId = searchPreviewCard
    ? searchPreviewImageId ||
      getImageSelectValue(searchPreviewCard.id) ||
      searchPreviewImages.find((image) => image.is_default)?.id ||
      ""
    : "";
  const searchPageCount = Math.max(1, Math.ceil(searchTotalCount / 100));
  const safeSearchPage = Math.min(searchPage, searchPageCount - 1);
  const visibleFilteredCards = filteredCards;

  useEffect(() => {
    const resultsElement = searchResultsRef.current;
    if (resultsElement && resultsElement.scrollTop !== 0) {
      resultsElement.scrollTop = 0;
    }
  }, [deferredSearchFilters, safeSearchPage]);

  useEffect(() => {
    if (!canRunDeckCardSearch(deferredSearchFilters)) {
      setSearchResults([]);
      setSearchTotalCount(0);
      setSearchLoading(false);
      setSearchError("");
      return;
    }

    let cancelled = false;
    const timer = window.setTimeout(async () => {
      setSearchLoading(true);
      setSearchError("");
      const result = await searchDeckCards({
        filters: deferredSearchFilters,
        page: safeSearchPage,
        pageSize: 100,
        preferredWorlds: resolveDeckSearchWorlds(searchWorlds, [...preferredWorlds]),
        excludedCardId: selectedFlag?.card_id
      });

      if (cancelled) return;
      setSearchLoading(false);
      if (result.error || !result.data) {
        setSearchResults([]);
        setSearchTotalCount(0);
        setSearchError(`カード検索に失敗しました。${result.error?.message ?? ""}`);
        return;
      }
      setSearchResults(result.data.items ?? []);
      setSearchTotalCount(result.data.totalCount ?? 0);
    }, 250);

    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, [deferredSearchFilters, preferredWorlds, safeSearchPage, searchWorlds, selectedFlag?.card_id]);
  const activeDraftDeckCards = useMemo(
    () => draftDeckCards.filter((item) => cardMap.get(item.cardId)?.is_active),
    [cardMap, draftDeckCards]
  );
  const displayedDeckCards = useMemo(() =>
    deckCardOrder === "fixed"
      ? [...activeDraftDeckCards].sort((left, right) =>
          compareDeckCardsFixed(cardMap.get(left.cardId)!, cardMap.get(right.cardId)!)
        )
      : activeDraftDeckCards,
    [activeDraftDeckCards, cardMap, deckCardOrder]
  );
  const visibleImageCardIds = useMemo(() => {
    return [
      ...new Set(
        [
          ...activeDraftDeckCards.map((draft) => draft.cardId),
          ...visibleFilteredCards.map((card) => card.id),
          ...(flagPickerOpen ? flags.map((flag) => flag.card_id) : []),
          selectedFlagCard?.id,
          selectedBuddyCard?.id,
          selectedKeyCard?.id,
          detailCard?.id
        ].filter(Boolean)
      )
    ] as string[];
  }, [
    activeDraftDeckCards,
    flagPickerOpen,
    flags,
    visibleFilteredCards,
    selectedFlagCard?.id,
    selectedBuddyCard?.id,
    selectedKeyCard?.id,
    detailCard?.id
  ]);
  const mainDeckTotal = activeDraftDeckCards.reduce((sum, item) => sum + item.quantity, 0);
  const canEditDeck = Boolean(
    currentUserId && (isNewDeckDraft || (deck && deck.owner_id === currentUserId))
  );
  const draggedDeckCard = draggedDeckCardId ? cardMap.get(draggedDeckCardId) : null;
  const shouldCreateAdditionalCopies = saveVisibilities.length > 1;
  const hasUnsavedChanges = isNewDeckDraft
    ? Boolean(
        deckName.trim() ||
          luminize.trim() ||
          keyword.trim() ||
          selectedFlagId ||
          selectedFlagImageId ||
          effectiveSelectedBuddyCardId ||
          selectedKeyCardId ||
          selectedBuddyImageId ||
          selectedSleeveSupplyId ||
          selectedPlaymatSupplyId ||
          saveVisibilities.length !== 1 || saveVisibilities[0] !== "private" ||
          deckEra ||
          draftDeckCards.length > 0
      )
    : deck
      ? deckName.trim() !== deck.name ||
        luminize.trim() !== (deck.luminize ?? "") ||
        keyword.trim() !== (deck.keyword ?? "") ||
        selectedFlagId !== (deck.flag_id ?? "") ||
        selectedFlagImageId !== (deck.selected_flag_image_id ?? "") ||
        effectiveSelectedBuddyCardId !== (deck.buddy_card_id ?? "") ||
        selectedKeyCardId !== (deck.key_card_id ?? "") ||
        selectedBuddyImageId !== (deck.selected_buddy_image_id ?? "") ||
        (selectedSleeveSupplyId || siteDefaultSleeveSupplyId) !==
          (deck.sleeve_supply_id ?? "") ||
        selectedPlaymatSupplyId !== (deck.playmat_supply_id ?? "") ||
        saveVisibilities.length !== 1 || saveVisibilities[0] !== (deck.deck_visibility ?? "private") ||
        deckEra !== (deck.era_key ?? "") ||
        !areDeckCardDraftsEqual(savedDeckCardDrafts, draftDeckCards)
      : false;

  useEffect(() => {
    const missingCardIds = visibleImageCardIds.filter(
      (cardId) =>
        !loadedImageCardIdsRef.current.has(cardId) &&
        !imagesByCard.has(cardId)
    );

    if (missingCardIds.length === 0) return;

    let cancelled = false;
    const pendingCardIds = new Set(missingCardIds);
    missingCardIds.forEach((cardId) => loadedImageCardIdsRef.current.add(cardId));

    async function loadImageBatch(cardIds: string[]) {
      if (cardIds.length === 0) return;
      try {
        const result = await loadCardImagesByCardIds(cardIds);
        if (cancelled || result.error) {
          cardIds.forEach((cardId) => {
            loadedImageCardIdsRef.current.delete(cardId);
            pendingCardIds.delete(cardId);
          });
          return;
        }
        cardIds.forEach((cardId) => pendingCardIds.delete(cardId));
        if (!result.data?.length) return;

        setImages((current) => {
          const knownIds = new Set(current.map((image) => image.id));
          const next = [...current];

          for (const image of result.data ?? []) {
            if (knownIds.has(image.id)) continue;
            knownIds.add(image.id);
            next.push(image);
          }

          return next;
        });
      } catch (error) {
        console.warn("デッキ編集のカード画像を読み込めませんでした。", error);
        cardIds.forEach((cardId) => {
          loadedImageCardIdsRef.current.delete(cardId);
          pendingCardIds.delete(cardId);
        });
      }
    }

    void loadImageBatch(missingCardIds);

    return () => {
      cancelled = true;
      pendingCardIds.forEach((cardId) => loadedImageCardIdsRef.current.delete(cardId));
    };
  }, [imagesByCard, visibleImageCardIds]);

  async function handleSaveDeck() {
    if (!canEditDeck) {
      setMessage("このデッキは所有者だけが編集できます。");
      return;
    }

    setSavingDeck(true);
    setMessage("");
    let targetDeck = deck;
    if (!targetDeck) {
      const draftDeckResult = await createDraftDeck({
        name: deckName.trim() || "無題のデッキ",
        deckVisibility,
        eraKey: deckEra || null
      });

      if (draftDeckResult.error || !draftDeckResult.data?.id) {
        console.error(draftDeckResult.error);
        setMessage(`デッキの作成に失敗しました。${draftDeckResult.error?.message ?? ""}`);
        setSavingDeck(false);
        return;
      }

      const createdDeckResult = await loadDeck(draftDeckResult.data.id);
      if (createdDeckResult.error || !createdDeckResult.data) {
        console.error(createdDeckResult.error);
        setMessage("作成したデッキ情報の読み込みに失敗しました。");
        setSavingDeck(false);
        return;
      }

      targetDeck = createdDeckResult.data;
      setDeck(targetDeck);
      setIsNewDeckDraft(false);
    }

    if (!targetDeck) {
      setMessage("保存対象のデッキ情報が見つかりません。");
      setSavingDeck(false);
      return;
    }

    const settingsResult = await updateDeckSettings({
      deckId: targetDeck.id,
      name: deckName.trim() || "無題のデッキ",
      luminize: luminize.trim() || null,
      keyword: keyword.trim() || null,
      flagId: selectedFlagId || null,
      buddyCardId: effectiveSelectedBuddyCardId || null,
      keyCardId: selectedKeyCardId || null,
      selectedFlagImageId: selectedFlagImageId || null,
      selectedBuddyImageId: selectedBuddyImageId || null,
      sleeveSupplyId: selectedSleeveSupplyId || null,
      playmatSupplyId: selectedPlaymatSupplyId || null,
      deckVisibility,
      eraKey: deckEra || null
    });

    if (settingsResult.error || !settingsResult.data) {
      console.error(settingsResult.error);
      setMessage(`デッキ設定の保存に失敗しました。${settingsResult.error?.message ?? ""}`);
      setSavingDeck(false);
      return;
    }

    const draftMap = createDeckCardDraftMap(draftDeckCards);
    const savedMap = createDeckCardDraftMap(savedDeckCardDrafts);
    const cardIds = Array.from(new Set([...draftMap.keys(), ...savedMap.keys()]));

    for (const cardId of cardIds) {
      const draft = draftMap.get(cardId);
      const saved = savedMap.get(cardId);
      if (
        draft &&
        saved &&
        draft.quantity === saved.quantity &&
        draft.selectedImageId === saved.selectedImageId &&
        draft.sortOrder === saved.sortOrder
      ) {
        continue;
      }

      const { error } = await setDeckCard({
        deckId: targetDeck.id,
        cardId,
        quantity: draft?.quantity ?? 0,
        sortOrder: draft?.sortOrder ?? saved?.sortOrder ?? 0,
        selectedImageId: draft?.selectedImageId ?? null
      });

      if (error) {
        console.error(error);
        setMessage(`デッキカードの保存に失敗しました。${error.message}`);
        setSavingDeck(false);
        return;
      }
    }

    if (shouldCreateAdditionalCopies) {
      for (const visibility of saveVisibilities.slice(1)) {
        const copyResult = await copyDeck({
          sourceDeckId: targetDeck.id,
          name: deckName.trim() || "無題のデッキ"
        });
        if (copyResult.error || !copyResult.data?.id) {
          console.error(copyResult.error);
          setMessage(`選択した保存先の追加作成に失敗しました。${copyResult.error?.message ?? ""}`);
          setSavingDeck(false);
          return;
        }
        const copiedDeckResult = await loadDeck(copyResult.data.id);
        if (copiedDeckResult.error || !copiedDeckResult.data) {
          setMessage("追加デッキの設定読み込みに失敗しました。");
          setSavingDeck(false);
          return;
        }
        const copiedDeck = copiedDeckResult.data;
        const copySettingsResult = await updateDeckSettings({
          deckId: copiedDeck.id,
          name: deckName.trim() || "無題のデッキ",
          luminize: luminize.trim() || null,
          keyword: keyword.trim() || null,
          flagId: selectedFlagId || null,
          buddyCardId: effectiveSelectedBuddyCardId || null,
          keyCardId: selectedKeyCardId || null,
          selectedFlagImageId: selectedFlagImageId || null,
          selectedBuddyImageId: selectedBuddyImageId || null,
          sleeveSupplyId: selectedSleeveSupplyId || null,
          playmatSupplyId: selectedPlaymatSupplyId || null,
          deckVisibility: visibility,
          eraKey: deckEra || null
        });
        if (copySettingsResult.error) {
          console.error(copySettingsResult.error);
          setMessage(`追加デッキの保存区分設定に失敗しました。${copySettingsResult.error.message}`);
          setSavingDeck(false);
          return;
        }
      }
    }

    setSavingDeck(false);
    setDiscardOnBack(false);
    router.push("/decks");
  }

  async function handleEditorBack() {
    if (savingDeck || discardingDraft) return;
    setMessage("");
    if (discardOnBack && deck) {
      setDiscardingDraft(true);
      try {
        const result = await deleteDeck(deck.id);
        if (result.error) {
          console.error(result.error);
          setMessage(`新規デッキを破棄できませんでした。${result.error.message}`);
          setDiscardingDraft(false);
          return;
        }
        if (!result.data) {
          setMessage("新規デッキを削除できませんでした。権限を確認してください。");
          setDiscardingDraft(false);
          return;
        }
      } catch (error) {
        console.error(error);
        setMessage("新規デッキを破棄できませんでした。通信状態を確認してください。");
        setDiscardingDraft(false);
        return;
      }
    }
    router.replace("/decks");
  }

  function setLocalCardQuantity(
    card: CardRecord,
    quantity: number,
    options: { preserveBuddy?: boolean } = {}
  ) {
    if (!canEditDeck) {
      setMessage("このデッキは所有者だけが編集できます。");
      return;
    }
    if (card.id === selectedFlag?.card_id) {
      setMessage("ゲーム開始フラッグは deck_cards には入れません。");
      return;
    }
    setCards((current) =>
      current.some((existingCard) => existingCard.id === card.id)
        ? current
        : [...current, card]
    );
    setMessage("");
    if (quantity <= 0) {
      if (!options.preserveBuddy && selectedBuddyCardId === card.id) {
        setSelectedBuddyCardId("");
        setSelectedBuddyImageId("");
      }
      if (selectedKeyCardId === card.id) setSelectedKeyCardId("");
      if (selectedDeckCardId === card.id) {
        setSelectedDeckCardId("");
      }
    }
    setDraftDeckCards((current) =>
      setDeckCardDraftQuantity(current, {
        cardId: card.id,
        quantity
      })
    );
  }

  function addCardAndSelect(card: CardRecord, quantity: number) {
    if (!canEditDeck || card.id === selectedFlag?.card_id) {
      setLocalCardQuantity(card, quantity);
      return;
    }
    setSelectedDeckCardId(card.id);
    setLocalCardQuantity(card, quantity);
    window.requestAnimationFrame(() => {
      deckCardButtonRefs.current.get(card.id)?.focus({ preventScroll: true });
    });
  }

  function getImageSelectValue(cardId: string) {
    return draftDeckCardMap.get(cardId)?.selectedImageId ?? "";
  }

  function showSearchPreview(cardId: string) {
    setSearchPreviewCardId(cardId);
    setSearchPreviewImageId(getImageSelectValue(cardId));
  }

  function getDetailImageSelectValue(cardId: string) {
    if (detailImageContext === "flag" && selectedFlagCard?.id === cardId) {
      return selectedFlagImageId;
    }
    if (detailImageContext === "buddy" && effectiveSelectedBuddyCardId === cardId) {
      return selectedBuddyImageId;
    }
    return getImageSelectValue(cardId);
  }

  function setDeckCardImage(cardId: string, selectedImageId: string | null) {
    if (!canEditDeck) return;
    setDraftDeckCards((current) =>
      setDeckCardDraftImage(current, {
        cardId,
        selectedImageId
      })
    );
  }

  function setDetailCardImage(cardId: string, selectedImageId: string | null) {
    if (!canEditDeck) return;
    if (detailImageContext === "flag" && selectedFlagCard?.id === cardId) {
      setSelectedFlagImageId(selectedImageId ?? "");
      return;
    }
    if (detailImageContext === "buddy" && effectiveSelectedBuddyCardId === cardId) {
      setSelectedBuddyImageId(selectedImageId ?? "");
      return;
    }
    setDeckCardImage(cardId, selectedImageId);
  }

  function openCardDetail(cardId: string, context: DetailImageContext = "deck") {
    setDetailCardId(cardId);
    setDetailImageContext(context);
  }

  function handleSearchFiltersChange(nextFilters: DeckCardSearchFilters) {
    setSearchPage(0);
    setSearchFilters(nextFilters);
  }

  function selectDeckCard(cardId: string) {
    setSelectedDeckCardId(cardId);
  }

  async function setAsBuddy(cardId: string) {
    if (!canEditDeck) return false;
    const card = cardMap.get(cardId);
    if (
      !draftDeckCardMap.has(cardId) ||
      !card ||
      !card.is_active ||
      card.card_type === "flag_card"
    ) {
      setMessage("バディにはデッキ内の有効なカードを選択してください。");
      return false;
    }
    const behaviorResult = await loadCardAbilityBehaviorKeyMap(
      draftDeckCards.map((draft) => draft.cardId)
    );
    const nextBehaviorMap = new Map(cardAbilityBehaviorMap);
    for (const [id, keys] of behaviorResult.data) nextBehaviorMap.set(id, keys);
    if (!behaviorResult.error) setCardAbilityBehaviorMap(nextBehaviorMap);
    const halfRole = getHyakuganHalfRole(card, nextBehaviorMap);
    let buddyCardId = cardId;
    if (halfRole) {
      const partner = draftDeckCards
        .map((draft) => cardMap.get(draft.cardId))
        .find((candidate) => getHyakuganHalfRole(candidate, nextBehaviorMap) === (halfRole === "heaven" ? "earth" : "heaven"));
      if (!partner) {
        setMessage("ヒャクガンヤミゲドウの天・地の半身を両方デッキに入れてください。");
        return false;
      }
      buddyCardId = halfRole === "heaven" ? card.id : partner.id;
    }
    setSelectedBuddyCardId(buddyCardId);
    if (selectedBuddyCardId !== buddyCardId) {
      setSelectedBuddyImageId("");
    }
    setMessage(halfRole
      ? "天・地の半身を複合バディに設定しました。保存ボタンで反映されます。"
      : "バディを選択しました。保存ボタンで反映されます。");
    return true;
  }

  function setAsKeyCard(cardId: string) {
    if (!canEditDeck) return;
    const card = cardMap.get(cardId);
    if (!draftDeckCardMap.has(cardId) || !card?.is_active || card.card_type === "flag_card") {
      setMessage("キーカードにはデッキ内の有効なカードを選択してください。");
      return;
    }
    setSelectedKeyCardId(cardId);
    setMessage("");
  }

  function closeCardDetail() {
    setDetailCardId("");
    setDetailImageContext("deck");
  }

  function handleDeckCardDrop(targetCardId: string) {
    if (!canEditDeck || deckCardOrder !== "free" || !draggedDeckCardId) return;
    setDraftDeckCards((current) =>
      reorderDeckCardDrafts(current, {
        draggedCardId: draggedDeckCardId,
        targetCardId
      })
    );
    setDraggedDeckCardId(null);
  }

  function handleSearchCardDropToDeck(targetCardId?: string) {
    if (!canEditDeck || !draggedSearchCardId) return;
    const card = cardMap.get(draggedSearchCardId);
    if (!card) return;
    const existing = draftDeckCardMap.get(card.id);
    setLocalCardQuantity(card, (existing?.quantity ?? 0) + 1);

    if (deckCardOrder === "free" && targetCardId && targetCardId !== card.id && !existing) {
      setDraftDeckCards((current) =>
        reorderDeckCardDrafts(current, {
          draggedCardId: card.id,
          targetCardId
        })
      );
    }

    setDraggedSearchCardId(null);
  }

  function handleDeckCardDropToSearch(cardId: string) {
    if (!canEditDeck) return;
    const card = cardMap.get(cardId);
    const existing = draftDeckCardMap.get(cardId);
    if (card && existing) {
      setLocalCardQuantity(card, existing.quantity - 1, { preserveBuddy: true });
    }
    setDraggedDeckCardId(null);
  }

  function renderSupplySelect(input: {
    label: string;
    value: string;
    supplies: BattleSupplyRecord[];
    fallbackText: string;
    defaultSupplyId?: string;
    defaultLabel?: string;
    onChange: (value: string) => void;
  }) {
    const selectedSupply =
      input.supplies.find((supply) => supply.id === input.value) ??
      (input.value === "" && input.defaultSupplyId
        ? input.supplies.find((supply) => supply.id === input.defaultSupplyId) ?? null
        : null);
    const imageUrl = getPublicSupplyImageUrl(selectedSupply?.image_path);

    return (
      <label>
        {input.label}
        <div className="dm-deck-supply-setting">
          <select
            value={input.value}
            onChange={(event) => input.onChange(event.target.value)}
            disabled={!canEditDeck}
          >
            <option value="">{input.defaultLabel ?? input.fallbackText}</option>
            {input.supplies
              .filter(
                (supply) =>
                  supply.id !== input.defaultSupplyId
              )
              .map((supply) => (
              <option key={supply.id} value={supply.id}>
                {supply.name}
              </option>
              ))}
          </select>
          {selectedSupply && imageUrl && (
            <div
              className={`dm-deck-supply-preview is-${selectedSupply.supply_type}`}
              title={selectedSupply.name}
            >
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={imageUrl} alt={selectedSupply.name} />
            </div>
          )}
        </div>
      </label>
    );
  }

  return (
    <AppShell>
      {loading ? (
        <AppCard title="読み込み中" description="デッキ情報を取得しています。" />
      ) : deck || isNewDeckDraft ? (
        <div className="dm-deck-editor-layout is-three-column">
          <aside className="dm-deck-editor-column dm-deck-editor-settings">
            <AppCard title="">
              <form
                className="dm-auth-form dm-card-form"
                onSubmit={(event) => {
                  event.preventDefault();
                  void handleSaveDeck();
                }}
              >
                <input
                  aria-label="デッキ名"
                  value={deckName}
                  onChange={(event) => setDeckName(event.target.value)}
                  disabled={!canEditDeck}
                  placeholder="デッキ名"
                />
                <input
                  aria-label="ルミナイズ（任意）"
                  value={luminize}
                  onChange={(event) => setLuminize(event.target.value)}
                  disabled={!canEditDeck}
                  maxLength={120}
                  placeholder="ルミナイズ（任意）"
                />

                <div className="dm-deck-linked-card-strip">
                  <button
                    type="button"
                    className="dm-deck-linked-card is-mini dm-deck-flag-picker"
                    title={selectedFlagCard ? `フラッグ: ${selectedFlagCard.name}` : "フラッグを選択"}
                    aria-label={selectedFlagCard ? `フラッグ画像: ${selectedFlagCard.name}` : "フラッグを選択"}
                    disabled={!selectedFlagCard && !canEditDeck}
                    onClick={() => {
                      if (selectedFlagCard) {
                        openCardDetail(selectedFlagCard.id, "flag");
                      } else {
                        setFlagPickerOpen(true);
                      }
                    }}
                    onDoubleClick={() => setFlagPickerOpen(true)}
                    onContextMenu={(event) => {
                      if (!canEditDeck) return;
                      event.preventDefault();
                      setFlagPickerOpen(true);
                    }}
                  >
                    {selectedFlagCard ? (
                      <CardViewer
                        card={selectedFlagCard}
                        images={imagesByCard.get(selectedFlagCard.id) ?? []}
                        selectedImageId={selectedFlagImageId || null}
                        variant="compact"
                        forcePortrait
                      />
                    ) : (
                      <span>フラッグを選択</span>
                    )}
                  </button>

                  <button
                    type="button"
                    className="dm-deck-linked-card is-mini dm-deck-buddy-drop-target"
                    title={selectedBuddyCard ? `バディ: ${selectedBuddyCard.name}` : "デッキ内カードをドロップしてバディに設定"}
                    aria-label={selectedBuddyCard ? `バディ画像: ${selectedBuddyCard.name}` : "バディカードのドロップ先"}
                    onClick={() => {
                      if (selectedBuddyCard) selectDeckCard(selectedBuddyCard.id);
                    }}
                    onDoubleClick={() => {
                      if (selectedBuddyCard) openCardDetail(selectedBuddyCard.id, "buddy");
                    }}
                    onDragOver={(event) => {
                      if (!canEditDeck || !event.dataTransfer.types.includes(DECK_CARD_DRAG_TYPE)) return;
                      event.preventDefault();
                      event.dataTransfer.dropEffect = "move";
                    }}
                    onDrop={(event) => {
                      const cardId = event.dataTransfer.getData(DECK_CARD_DRAG_TYPE);
                      if (!canEditDeck || !cardId) return;
                      event.preventDefault();
                      event.stopPropagation();
                      void setAsBuddy(cardId);
                      setDraggedDeckCardId(null);
                    }}
                  >
                    {selectedBuddyComposite ? (
                      <div className="dm-deck-buddy-composite" aria-label="ヒャクガンヤミゲドウ複合バディ">
                        {[selectedBuddyComposite.heaven, selectedBuddyComposite.earth].map((card) => {
                          const draft = draftDeckCardMap.get(card.id);
                          return (
                            <CardViewer
                              key={card.id}
                              card={card}
                              images={imagesByCard.get(card.id) ?? []}
                              selectedImageId={card.id === selectedBuddyComposite.heaven.id ? selectedBuddyImageId || draft?.selectedImageId : draft?.selectedImageId}
                              variant="compact"
                              className="dm-deck-buddy-composite-piece"
                              preserveOrientation
                            />
                          );
                        })}
                      </div>
                    ) : selectedBuddyCard ? (
                      <CardViewer
                        card={selectedBuddyCard}
                        images={imagesByCard.get(selectedBuddyCard.id) ?? []}
                        selectedImageId={selectedBuddyImageId || null}
                        variant="compact"
                        preserveOrientation={isHyakuganYamigedoCard(selectedBuddyCard)}
                        forcePortrait={!isHyakuganYamigedoCard(selectedBuddyCard)}
                      />
                    ) : (
                      <span>バディカード</span>
                    )}
                  </button>
                </div>

                <div className="dm-deck-key-card-row">
                  <div className="dm-deck-key-card-setting">
                    <div className="dm-deck-key-card-slot">
                      <button
                        type="button"
                        className="dm-deck-linked-card is-mini dm-deck-key-drop-target"
                        title={selectedKeyCard ? `キーカード: ${selectedKeyCard.name}` : "デッキ内カードをドロップしてキーカードに設定"}
                        aria-label={selectedKeyCard ? `キーカード: ${selectedKeyCard.name}` : "キーカードのドロップ先"}
                        disabled={!canEditDeck}
                        onClick={() => setKeyCardPickerOpen(true)}
                        onDragOver={(event) => {
                          if (!canEditDeck || !event.dataTransfer.types.includes(DECK_CARD_DRAG_TYPE)) return;
                          event.preventDefault();
                          event.dataTransfer.dropEffect = "move";
                        }}
                        onDrop={(event) => {
                          const cardId = event.dataTransfer.getData(DECK_CARD_DRAG_TYPE);
                          if (!canEditDeck || !cardId) return;
                          event.preventDefault();
                          event.stopPropagation();
                          setAsKeyCard(cardId);
                          setDraggedDeckCardId(null);
                        }}
                      >
                        {selectedKeyCard ? (
                          <CardViewer
                            card={selectedKeyCard}
                            images={imagesByCard.get(selectedKeyCard.id) ?? []}
                            selectedImageId={getImageSelectValue(selectedKeyCard.id) || null}
                            variant="compact"
                          />
                        ) : (
                          <span className="dm-deck-key-card-placeholder">
                            <span>キーカード</span>
                            <span>（任意）</span>
                          </span>
                        )}
                      </button>
                      {selectedKeyCard && (
                        <button
                          type="button"
                          className="dm-deck-key-card-clear"
                          aria-label="キーカードを解除"
                          title="キーカードを解除"
                          disabled={!canEditDeck}
                          onClick={() => setSelectedKeyCardId("")}
                        >
                          ×
                        </button>
                      )}
                    </div>
                  </div>

                  <textarea
                    className="dm-deck-keyword-input"
                    aria-label="キーワード（任意）"
                    placeholder="キーワード（任意）"
                    value={keyword}
                    onChange={(event) => setKeyword(event.target.value)}
                    disabled={!canEditDeck}
                    rows={4}
                  />
                </div>

                <button
                  type="button"
                  className="dm-button secondary dm-deck-supply-open"
                  onClick={() => setSupplyPickerOpen(true)}
                  disabled={!canEditDeck}
                >
                  サプライを選択
                  <small>
                    スリーブ: {sleeveSupplies.find((item) => item.id === selectedSleeveSupplyId)?.name ?? "カード"}
                    ／プレイマット: {playmatSupplies.find((item) => item.id === selectedPlaymatSupplyId)?.name ?? "なし"}
                  </small>
                </button>

                <label>
                  年代
                  <select
                    value={deckEra}
                    onChange={(event) => setDeckEra(event.target.value as DeckEraKey | "")}
                    disabled={!canEditDeck}
                  >
                    <option value="">未設定</option>
                    {DECK_ERA_OPTIONS.map((option) => (
                      <option key={option.value} value={option.value}>
                        {option.label}
                      </option>
                    ))}
                  </select>
                </label>

                <fieldset className="dm-deck-visibility-options" disabled={!canEditDeck}>
                  <legend>保存方法</legend>
                  {DECK_VISIBILITY_OPTIONS.map((option) => (
                    <span className="dm-checkbox-label" key={option.value}>
                      <input
                        type="checkbox"
                        checked={saveVisibilities.includes(option.value)}
                        onChange={(event) => {
                          setSaveVisibilities((current) => {
                            const next = event.target.checked
                              ? [...current, option.value]
                              : current.filter((value) => value !== option.value);
                            return next.length > 0 ? next : ["private"];
                          });
                        }}
                      />
                      {option.label}
                    </span>
                  ))}
                </fieldset>

                <Button
                  type="submit"
                  variant="primary"
                  loading={savingDeck}
                  disabled={!canEditDeck || !hasUnsavedChanges}
                  fullWidth
                >
                  {!canEditDeck ? "閲覧中" : hasUnsavedChanges ? "デッキを保存" : "保存済み"}
                </Button>
                {discardOnBack || isNewDeckDraft ? (
                  <Button
                    type="button"
                    variant="secondary"
                    loading={discardingDraft}
                    disabled={savingDeck}
                    fullWidth
                    onClick={() => void handleEditorBack()}
                  >
                    戻る
                  </Button>
                ) : (
                  <BackButton fallbackHref="/decks" fullWidth />
                )}
              </form>
            </AppCard>
          </aside>
          <main className="dm-deck-editor-column dm-deck-editor-deck">
            <AppCard title="">
              <div className="dm-deck-list-header">
                <span>デッキ内カード</span>
                <select
                  className="dm-deck-order-select"
                  aria-label="デッキ内カードの表示順"
                  value={deckCardOrder}
                  onChange={(event) => setDeckCardOrder(event.target.value as "free" | "fixed")}
                >
                  <option value="free">自由順</option>
                  <option value="fixed">固定順</option>
                </select>
                <div className="dm-deck-total-panel is-compact" aria-label="デッキ総枚数">
                  <b>デッキ枚数</b>
                  <span>{mainDeckTotal}枚</span>
                </div>
              </div>
              <div
                className={`dm-deck-visual-grid${
                  draggedSearchCardId ? " is-drop-target" : ""
                }`}
                aria-label="編集中デッキのカード一覧"
                onDragOver={(event) => {
                  if (!draggedSearchCardId) return;
                  event.preventDefault();
                  event.dataTransfer.dropEffect = "copy";
                }}
                onDrop={(event) => {
                  if (!draggedSearchCardId) return;
                  event.preventDefault();
                  handleSearchCardDropToDeck();
                }}
              >
                {displayedDeckCards.map((item) => {
                  const card = cardMap.get(item.cardId);
                  if (!card) return null;
                  return (
                    <button
                      key={item.cardId}
                      type="button"
                      ref={(element) => {
                        if (element) deckCardButtonRefs.current.set(item.cardId, element);
                        else deckCardButtonRefs.current.delete(item.cardId);
                      }}
                      className={`dm-deck-visual-card${
                        draggedDeckCardId === item.cardId ? " is-dragging" : ""
                      }${selectedDeckCardId === item.cardId ? " is-selected" : ""}`}
                      draggable={canEditDeck}
                      title={`${card.name} / ${getCardTypeLabel(card.card_type)} ×${item.quantity}`}
                      onClick={() => selectDeckCard(card.id)}
                      onDoubleClick={() => showSearchPreview(card.id)}
                      onKeyDown={(event) => {
                        if (!canEditDeck) return;
                        if (event.key === "ArrowLeft") {
                          event.preventDefault();
                          setLocalCardQuantity(card, item.quantity + 1);
                        } else if (event.key === "ArrowRight") {
                          event.preventDefault();
                          setLocalCardQuantity(card, item.quantity - 1);
                        } else if (event.key === "Delete" || event.key === "Backspace") {
                          event.preventDefault();
                          setLocalCardQuantity(card, 0);
                        }
                      }}
                      onDragStart={(event) => {
                        if (!canEditDeck) {
                          event.preventDefault();
                          return;
                        }
                        setDraggedDeckCardId(item.cardId);
                        event.dataTransfer.effectAllowed = "move";
                        event.dataTransfer.setData(DECK_CARD_DRAG_TYPE, item.cardId);
                        event.dataTransfer.setData("text/plain", item.cardId);
                      }}
                      onDragOver={(event) => {
                        if (draggedSearchCardId) {
                          event.preventDefault();
                          event.dataTransfer.dropEffect = "copy";
                          return;
                        }
                        if (deckCardOrder !== "free" || !draggedDeckCardId || draggedDeckCardId === item.cardId) return;
                        event.preventDefault();
                        event.dataTransfer.dropEffect = "move";
                      }}
                      onDrop={(event) => {
                        event.preventDefault();
                        event.stopPropagation();
                        if (draggedSearchCardId) {
                          handleSearchCardDropToDeck(item.cardId);
                          return;
                        }
                        handleDeckCardDrop(item.cardId);
                      }}
                      onDragEnd={() => {
                        setDraggedDeckCardId(null);
                        setDraggedSearchCardId(null);
                      }}
                    >
                      <CardViewer
                        card={card}
                        images={imagesByCard.get(card.id) ?? []}
                        selectedImageId={item.selectedImageId}
                        variant="compact"
                        forcePortrait
                      />
                      <span className="dm-deck-visual-count">×{item.quantity}</span>
                    </button>
                  );
                })}
                {activeDraftDeckCards.length === 0 && (
                  <p className="dm-muted-text">まだカードが追加されていません。</p>
                )}
              </div>

              {selectedDeckCard && selectedDeckDraft && (
                <div className="dm-deck-selected-summary">
                  <b>
                    {selectedDeckCard.name} / ×{selectedDeckDraft.quantity}
                  </b>
                  {(effectiveSelectedBuddyCardId === selectedDeckCard.id ||
                    (selectedBuddyComposite &&
                      [selectedBuddyComposite.heaven.id, selectedBuddyComposite.earth.id].includes(selectedDeckCard.id))) && <span>バディ</span>}
                  <p className="dm-muted-text">←で1枚追加、→で1枚減少、Deleteで削除</p>
                </div>
              )}
            </AppCard>
          </main>

          <aside className="dm-deck-editor-column dm-deck-editor-search">
            <AppCard title="">
              <div className="dm-deck-search-layout">
                <div className="dm-deck-search-card-column">
                  <div
                    className="dm-deck-list dm-deck-search-results"
                    ref={searchResultsRef}
                  >
                <div className="dm-deck-search-grid">
                  {visibleFilteredCards.map((card) => {
                    const existing = draftDeckCardMap.get(card.id);
                    return (
                      <button
                        key={card.id}
                        type="button"
                        className={`dm-deck-search-card${
                          draggedSearchCardId === card.id
                            ? " is-dragging"
                            : selectedSearchCardId === card.id
                              ? " is-selected"
                              : ""
                        }`}
                        draggable={canEditDeck}
                        aria-pressed={selectedSearchCardId === card.id}
                        onDragOver={(event) => {
                          if (!canEditDeck || !event.dataTransfer.types.includes(DECK_CARD_DRAG_TYPE)) return;
                          event.preventDefault();
                          event.dataTransfer.dropEffect = "move";
                        }}
                        onDrop={(event) => {
                          const cardId = event.dataTransfer.getData(DECK_CARD_DRAG_TYPE);
                          if (!canEditDeck || !cardId) return;
                          event.preventDefault();
                          event.stopPropagation();
                          handleDeckCardDropToSearch(cardId);
                        }}
                        onClick={() => setSelectedSearchCardId(card.id)}
                        onDoubleClick={() => showSearchPreview(card.id)}
                        onKeyDown={(event) => {
                          if (event.key === "ArrowLeft" && canEditDeck) {
                            event.preventDefault();
                            addCardAndSelect(card, (existing?.quantity ?? 0) + 1);
                            return;
                          }
                          if ((event.key === "Enter" || event.key === " ") && canEditDeck) {
                            event.preventDefault();
                            setLocalCardQuantity(card, (existing?.quantity ?? 0) + 1);
                          }
                        }}
                        onDragStart={(event) => {
                          if (!canEditDeck) {
                            event.preventDefault();
                            return;
                          }
                          setDraggedSearchCardId(card.id);
                          event.dataTransfer.effectAllowed = "copy";
                          event.dataTransfer.setData("text/plain", card.id);
                        }}
                        onDragEnd={() => setDraggedSearchCardId(null)}
                      >
                        <CardViewer
                          card={card}
                          images={imagesByCard.get(card.id) ?? []}
                          variant="compact"
                        />
                        {existing && <span className="dm-deck-search-count">×{existing.quantity}</span>}
                      </button>
                    );
                  })}
                </div>
                {!canRunDeckCardSearch(searchFilters) ? (
                  <p className="dm-muted-text">詳細検索からワールド、特殊フラッグまたは属性を選択してください。</p>
                ) : searchError ? (
                  <p className="dm-form-message">{searchError}</p>
                ) : searchLoading ? (
                  <p className="dm-muted-text">カードを検索しています...</p>
                ) : searchTotalCount === 0 && (
                  <p className="dm-muted-text">条件に合うカードがありません。</p>
                )}
                {searchTotalCount > 100 && (
                  <div className="dm-deck-search-pagination">
                    <Button
                      type="button"
                      size="sm"
                      variant="secondary"
                      disabled={safeSearchPage === 0}
                      onClick={() => setSearchPage((current) => Math.max(0, current - 1))}
                    >
                      前の100件
                    </Button>
                    <span>
                      {safeSearchPage + 1} / {searchPageCount}ページ
                    </span>
                    <Button
                      type="button"
                      size="sm"
                      variant="secondary"
                      disabled={safeSearchPage >= searchPageCount - 1}
                      onClick={() =>
                        setSearchPage((current) => Math.min(searchPageCount - 1, current + 1))
                      }
                    >
                      次の100件
                    </Button>
                  </div>
                )}
                  </div>
                </div>

                <aside className="dm-deck-search-side">
                  <div className="dm-deck-search-selected-preview">
                    {searchPreviewCard ? (
                      <>
                        <div className="dm-deck-search-preview-main">
                          <CardViewer
                            card={searchPreviewCard}
                            images={searchPreviewImages}
                            selectedImageId={activeSearchPreviewImageId || null}
                            className={`dm-deck-search-preview-image${searchPreviewCard.orientation === "horizontal" ? " is-horizontal" : ""}`}
                            preserveOrientation={searchPreviewCard.orientation === "horizontal"}
                            progressiveImage
                          />
                        </div>
                        <div className="dm-deck-search-preview-thumbnails" aria-label="登録画像">
                          {searchPreviewImages.map((image, index) => (
                            <button
                              key={image.id}
                              type="button"
                              className={`dm-deck-search-preview-thumbnail${activeSearchPreviewImageId === image.id ? " is-selected" : ""}`}
                              aria-label={`画像${index + 1}${image.is_default ? "、デフォルト" : ""}をプレビュー`}
                              aria-pressed={activeSearchPreviewImageId === image.id}
                              title={`画像${index + 1}${image.is_default ? " / Default" : ""}`}
                              onClick={() => setSearchPreviewImageId(image.id)}
                            >
                              <CardViewer
                                card={searchPreviewCard}
                                images={searchPreviewImages}
                                selectedImageId={image.id}
                                variant="compact"
                              />
                            </button>
                          ))}
                        </div>
                        <Button
                          type="button"
                          variant="primary"
                          fullWidth
                          disabled={
                            !canEditDeck ||
                            !draftDeckCardMap.has(searchPreviewCard.id) ||
                            !activeSearchPreviewImageId
                          }
                          onClick={() => {
                            setDeckCardImage(
                              searchPreviewCard.id,
                              activeSearchPreviewImageId || null
                            );
                            setMessage("選択した画像を反映しました。保存ボタンで保存してください。");
                          }}
                        >
                          {draftDeckCardMap.has(searchPreviewCard.id)
                            ? "この画像を使う"
                            : "デッキに追加後に設定できます"}
                        </Button>
                      </>
                    ) : (
                      <span className="dm-muted-text">カードを選択してください。</span>
                    )}
                  </div>
                  <form
                    className="dm-auth-form dm-card-form dm-deck-search-side-controls"
                    onSubmit={(event) => event.preventDefault()}
                  >
                    <DeckCardSearchPanel
                      filters={searchFilters}
                      worlds={searchWorlds}
                      sets={cardSets}
                      onChange={handleSearchFiltersChange}
                    />
                  </form>
                </aside>
              </div>
            </AppCard>
          </aside>
        </div>
      ) : (
        <AppCard title="エラー" description={message || "デッキが見つかりません。"} />
      )}

      {message && deck && <p className="dm-form-message">{message}</p>}

      {flagPickerOpen && (
        <div
          className="dm-card-detail-modal-backdrop"
          role="presentation"
          onClick={() => setFlagPickerOpen(false)}
        >
          <section
            className="dm-card-detail-modal dm-deck-picker-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="deck-flag-picker-title"
            onClick={(event) => event.stopPropagation()}
          >
            <header className="dm-card-detail-modal-header">
              <div>
                <p className="dm-kicker">FLAG PICKER</p>
                <h2 id="deck-flag-picker-title">フラッグを選択</h2>
              </div>
              <button
                type="button"
                className="dm-dialog-close"
                onClick={() => setFlagPickerOpen(false)}
              >
                ×
              </button>
            </header>
            <div className="dm-deck-picker-list">
              <button
                type="button"
                className={`dm-deck-picker-option${!selectedFlagId ? " is-selected" : ""}`}
                disabled={!canEditDeck}
                onClick={() => {
                  setSelectedFlagId("");
                  setSelectedFlagImageId("");
                  setSearchFilters((current) => ({
                    ...current,
                    worlds: [],
                    specialFlags: [],
                    races: []
                  }));
                  setSearchPage(0);
                  setFlagPickerOpen(false);
                }}
              >
                <span>
                  <b>未選択</b>
                  <small>あとで選択します</small>
                </span>
              </button>
              {flags.map((flag) => {
                const flagCard = flag.card_id ? cardMap.get(flag.card_id) ?? null : null;
                return (
                  <button
                    key={flag.id}
                    type="button"
                    className={`dm-deck-picker-option${
                      selectedFlagId === flag.id ? " is-selected" : ""
                    }`}
                    disabled={!canEditDeck}
                    onClick={() => {
                      setSelectedFlagId(flag.id);
                      setSelectedFlagImageId("");
                      setSearchFilters((current) => ({
                        ...current,
                        worlds: getFlagSearchWorlds(searchWorlds, flag, flagCard),
                        specialFlags: getFlagSearchSpecialFlags(flag, flagCard),
                        races: getFlagSearchRaceKeywords(flag, flagCard)
                      }));
                      setSearchPage(0);
                      setFlagPickerOpen(false);
                    }}
                  >
                    {flagCard && (
                      <CardViewer
                        card={flagCard}
                        images={imagesByCard.get(flagCard.id) ?? []}
                        selectedImageId={null}
                        variant="compact"
                        forcePortrait
                      />
                    )}
                    <span>
                      <b>{getFlagName(flag, flagCard)}</b>
                      <small>
                        手札{flag.initial_hand} / ゲージ{flag.initial_gauge} / ライフ
                        {flag.initial_life}
                      </small>
                    </span>
                  </button>
                );
              })}
              {flags.length === 0 && (
                <p className="dm-muted-text">選択できるフラッグがありません。</p>
              )}
            </div>
          </section>
        </div>
      )}

      {buddyPickerOpen && (
        <div
          className="dm-card-detail-modal-backdrop"
          role="presentation"
          onClick={() => setBuddyPickerOpen(false)}
        >
          <section
            className="dm-card-detail-modal dm-deck-picker-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="deck-buddy-picker-title"
            onClick={(event) => event.stopPropagation()}
          >
            <header className="dm-card-detail-modal-header">
              <div>
                <p className="dm-kicker">BUDDY PICKER</p>
                <h2 id="deck-buddy-picker-title">バディを選択</h2>
              </div>
              <button
                type="button"
                className="dm-dialog-close"
                onClick={() => setBuddyPickerOpen(false)}
              >
                ×
              </button>
            </header>
            <div className="dm-deck-picker-list">
              <button
                type="button"
                className={`dm-deck-picker-option${
                  !effectiveSelectedBuddyCardId ? " is-selected" : ""
                }`}
                disabled={!canEditDeck}
                onClick={() => {
                  setSelectedBuddyCardId("");
                  setSelectedBuddyImageId("");
                  setBuddyPickerOpen(false);
                }}
              >
                <span>
                  <b>未選択</b>
                  <small>デッキ内カードからあとで選択します</small>
                </span>
              </button>
              {buddyCandidates.map((card) => (
                <button
                  key={card.id}
                  type="button"
                  className={`dm-deck-picker-option${
                    effectiveSelectedBuddyCardId === card.id ||
                    (selectedBuddyComposite &&
                      [selectedBuddyComposite.heaven.id, selectedBuddyComposite.earth.id].includes(card.id))
                      ? " is-selected"
                      : ""
                  }`}
                  disabled={!canEditDeck}
                  onClick={() => {
                    void setAsBuddy(card.id).then((success) => {
                      if (success) setBuddyPickerOpen(false);
                    });
                  }}
                >
                  <CardViewer
                    card={card}
                    images={imagesByCard.get(card.id) ?? []}
                    selectedImageId={getImageSelectValue(card.id) || null}
                    variant="compact"
                  />
                  <span>
                    <b>{card.name}</b>
                    <small>{getCardTypeLabel(card.card_type)}</small>
                  </span>
                </button>
              ))}
              {buddyCandidates.length === 0 && (
                <p className="dm-muted-text">バディ候補はデッキへカードを追加すると表示されます。</p>
              )}
            </div>
          </section>
        </div>
      )}

      {keyCardPickerOpen && (
        <div className="dm-card-detail-modal-backdrop" role="presentation" onClick={() => setKeyCardPickerOpen(false)}>
          <section
            className="dm-card-detail-modal dm-deck-picker-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="deck-key-card-picker-title"
            onClick={(event) => event.stopPropagation()}
          >
            <header className="dm-card-detail-modal-header">
              <div><p className="dm-kicker">KEY CARD</p><h2 id="deck-key-card-picker-title">キーカードを選択</h2></div>
              <button type="button" className="dm-dialog-close" onClick={() => setKeyCardPickerOpen(false)}>×</button>
            </header>
            <div className="dm-deck-picker-list">
              <button
                type="button"
                className={`dm-deck-picker-option${!selectedKeyCardId ? " is-selected" : ""}`}
                disabled={!canEditDeck}
                onClick={() => { setSelectedKeyCardId(""); setKeyCardPickerOpen(false); }}
              ><span><b>未選択</b><small>キーカードなし</small></span></button>
              {buddyCandidates.map((card) => (
                <button
                  key={card.id}
                  type="button"
                  className={`dm-deck-picker-option${selectedKeyCardId === card.id ? " is-selected" : ""}`}
                  disabled={!canEditDeck}
                  onClick={() => { setSelectedKeyCardId(card.id); setKeyCardPickerOpen(false); }}
                >
                  <CardViewer card={card} images={imagesByCard.get(card.id) ?? []} selectedImageId={getImageSelectValue(card.id) || null} variant="compact" />
                  <span><b>{card.name}</b><small>{getCardTypeLabel(card.card_type)}</small></span>
                </button>
              ))}
              {buddyCandidates.length === 0 && <p className="dm-muted-text">キーカード候補はデッキへカードを追加すると表示されます。</p>}
            </div>
          </section>
        </div>
      )}

      {supplyPickerOpen && (
        <div className="dm-card-detail-modal-backdrop" role="presentation" onClick={() => setSupplyPickerOpen(false)}>
          <section
            className="dm-card-detail-modal dm-deck-supply-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="deck-supply-picker-title"
            onClick={(event) => event.stopPropagation()}
          >
            <header className="dm-card-detail-modal-header">
              <div><p className="dm-kicker">SUPPLY</p><h2 id="deck-supply-picker-title">サプライを選択</h2></div>
              <button type="button" className="dm-dialog-close" onClick={() => setSupplyPickerOpen(false)}>×</button>
            </header>
            <div className="dm-deck-supply-modal-fields">
              {renderSupplySelect({ label: "スリーブ", value: selectedSleeveSupplyId, supplies: sleeveSupplies, fallbackText: "サイト共通のデフォルトを使う", defaultSupplyId: siteDefaultSleeveSupplyId, defaultLabel: "カード", onChange: setSelectedSleeveSupplyId })}
              {renderSupplySelect({ label: "プレイマット", value: selectedPlaymatSupplyId, supplies: playmatSupplies, fallbackText: "プレイマットなし", onChange: setSelectedPlaymatSupplyId })}
            </div>
          </section>
        </div>
      )}

      {detailCard && (
        <div className="dm-card-detail-modal-backdrop" role="presentation" onClick={closeCardDetail}>
          <section
            className="dm-card-detail-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="deck-card-detail-title"
            onClick={(event) => event.stopPropagation()}
          >
            <header className="dm-card-detail-modal-header">
              <div>
                <p className="dm-kicker">CARD DETAIL</p>
                <h2 id="deck-card-detail-title">{detailCard.name}</h2>
              </div>
              <button type="button" className="dm-dialog-close" onClick={closeCardDetail}>
                ×
              </button>
            </header>

            <div className="dm-card-detail-modal-body">
              <CardViewer
                card={detailCard}
                images={imagesByCard.get(detailCard.id) ?? []}
                selectedImageId={getDetailImageSelectValue(detailCard.id) || null}
              />

              <div className="dm-card-detail-meta">
                {detailDeckDraft || detailIsSelectedFlag || detailIsSelectedBuddy ? (
                  <>
                    <div className="dm-card-detail-image-grid" aria-label="使用画像候補">
                      {(imagesByCard.get(detailCard.id) ?? []).map((image, index) => (
                        <button
                          key={image.id}
                          type="button"
                          className={`dm-card-detail-image-option${
                            getDetailImageSelectValue(detailCard.id) === image.id
                              ? " is-selected"
                              : ""
                          }`}
                          disabled={!canEditDeck}
                          onClick={() => setDetailCardImage(detailCard.id, image.id)}
                        >
                          <CardViewer
                            card={detailCard}
                            images={imagesByCard.get(detailCard.id) ?? []}
                            selectedImageId={image.id}
                            variant="compact"
                          />
                          <span>
                            画像{index + 1}
                            {image.is_default ? " / Default" : ""}
                          </span>
                        </button>
                      ))}
                    </div>

                    {detailDeckDraft ? (
                      <div className="dm-dialog-actions">
                        <span className="dm-card-detail-quantity">
                          {detailDeckDraft.quantity}枚
                        </span>
                        <span className="dm-muted-text">矢印キーで枚数変更、Deleteで削除</span>
                      </div>
                    ) : (
                      <p className="dm-muted-text">
                        フラッグカードです。デッキ設定として画像を選択できます。
                      </p>
                    )}
                  </>
                ) : (
                  <Button
                    variant="primary"
                    disabled={!canEditDeck}
                    onClick={() => setLocalCardQuantity(detailCard, 1)}
                  >
                    デッキへ追加
                  </Button>
                )}
              </div>
            </div>
          </section>
        </div>
      )}
    </AppShell>
  );
}

