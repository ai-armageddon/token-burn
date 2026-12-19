// Keep logical sizes in step with DeckLayout.swift.
export const PAGE_SIZE = 5;

export function deckLayout(accounts: number, compact: boolean, vertical: boolean) {
  const paged = accounts > PAGE_SIZE;
  if (!vertical) {
    return {
      width: compact ? 298 : 428,
      height: compact ? (paged ? 140 : 120) : 241,
      tileWidth: compact ? 54 : accounts >= PAGE_SIZE ? 76 : 95,
    };
  }
  const rows = Math.max(1, Math.min(accounts, PAGE_SIZE));
  const header = compact ? 60 : 38;
  const tiles = compact ? 8 + rows * 48 : 12 + rows * 68;
  const footer = compact ? (paged ? 24 : 0) : 28;
  return {
    width: compact ? 132 : 298,
    height: header + 1 + tiles + footer,
    tileWidth: compact ? 122 : 282,
  };
}
