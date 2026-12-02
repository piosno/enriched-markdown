import type { RangeBounds } from './rangeBounds';

// Line-scoped block types. Every line is a paragraph until a block handler
// claims it.
export type BlockType =
  | 'paragraph'
  | 'h1'
  | 'h2'
  | 'h3'
  | 'h4'
  | 'h5'
  | 'h6'
  | 'unordered-list-item'
  | 'ordered-list-item'
  // Budops fork: a block image - a line holding exactly one U+FFFC, which
  // stands for `![alt](url)`.
  | 'image';

export const HEADING_BLOCK_TYPES = [
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
] as const;

export const LIST_ITEM_BLOCK_TYPES: ReadonlySet<BlockType> = new Set([
  'unordered-list-item',
  'ordered-list-item',
]);

// Block types whose emptied line persists as a zero-length anchor (an emptied
// heading stays a heading, an emptied list item keeps its marker).
export const ANCHORED_BLOCK_TYPES: ReadonlySet<BlockType> = new Set([
  ...HEADING_BLOCK_TYPES,
  ...LIST_ITEM_BLOCK_TYPES,
]);

export function isListItem(block: BlockRange | null): block is BlockRange {
  return block !== null && LIST_ITEM_BLOCK_TYPES.has(block.type);
}

const HEADING_BLOCK_TYPES_SET: ReadonlySet<BlockType> = new Set(
  HEADING_BLOCK_TYPES
);

export function isHeading(block: BlockRange | null): block is BlockRange {
  return block !== null && HEADING_BLOCK_TYPES_SET.has(block.type);
}

export function blockTypeForHeadingLevel(level: number): BlockType | null {
  return HEADING_BLOCK_TYPES[level - 1] ?? null;
}

// Maximum list nesting depth (0-based).
export const MAX_LIST_DEPTH = 5;

// A list line at depth d is indented (d + 1) * LIST_INDENT_PER_DEPTH px and
// its marker draws in the last slot (mirrors kENRMListIndentPerDepth).
export const LIST_INDENT_PER_DEPTH = 18;

// The character a block image occupies, alone on its line.
export const IMAGE_CHAR = '\uFFFC';
export const IMAGE_CHAR_CODE = 0xfffc;

export interface BlockImage {
  url: string;
  alt: string;
}

// `level` is a generic payload: headings keep the H-level (1-6), list items
// their nesting depth. `ordinal` is the 1-based position of an ordered list
// item among adjacent siblings at the same depth, recomputed by the store.
// `image` is set on (and only on) an `image` block.
export interface BlockRange extends RangeBounds {
  type: BlockType;
  level: number;
  ordinal: number;
  image?: BlockImage;
}

export function createBlockRange(
  type: BlockType,
  start: number,
  end: number,
  level = 0,
  image?: BlockImage
): BlockRange {
  const block: BlockRange = { type, start, end, level, ordinal: 1 };
  if (type === 'image' && image !== undefined) {
    block.image = { url: image.url, alt: image.alt };
  }
  return block;
}

export function isImageBlock(
  block: BlockRange | null | undefined
): block is BlockRange & { image: BlockImage } {
  return (
    block !== null &&
    block !== undefined &&
    block.type === 'image' &&
    block.image !== undefined
  );
}
