import type { BattleState, PlayerState } from "@/types/battle";

export const BATTLE_ACTIVITY_LOG_LIMIT = 15;

export function trimPlayerActivityLogs(state: PlayerState): PlayerState {
  const logs = state.activityLogs;
  if (!logs || logs.length <= BATTLE_ACTIVITY_LOG_LIMIT) return state;

  return {
    ...state,
    activityLogs: logs.slice(-BATTLE_ACTIVITY_LOG_LIMIT)
  };
}

export function trimBattleActivityLogs(state: BattleState): BattleState {
  return {
    ...state,
    players: {
      ...state.players,
      self: trimPlayerActivityLogs(state.players.self),
      opponent: trimPlayerActivityLogs(state.players.opponent)
    }
  };
}
