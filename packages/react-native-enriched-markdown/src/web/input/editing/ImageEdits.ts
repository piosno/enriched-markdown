import type { ParseResult } from '../formatting/InputParser';
import type { TextEdit } from '../model/textEdit';

// Budops fork: the edit rules around block images. A block image is a line
// holding exactly one U+FFFC; an edit that would put text on that line, merge
// it into a neighbour or leave an empty line where an image was deleted is
// rewritten here, before it reaches the model. Pure, so each rule is tested on
// its own.

const NEWLINE = '\n';

export interface ImageEditContext {
  readonly text: string;
  // Whether `position` holds a block image's character.
  isImageAt(position: number): boolean;
}

export interface AdjustedEdit {
  edit: TextEdit;
  // Where the caret lands, when the rewrite moved it off the default (the end
  // of the inserted text). Undefined when the edit is unchanged.
  caret?: number;
}

function containsImage(
  context: ImageEditContext,
  start: number,
  end: number
): boolean {
  for (
    let at = context.text.indexOf('￼', start);
    at !== -1 && at < end;
    at = context.text.indexOf('￼', at + 1)
  ) {
    if (context.isImageAt(at)) {
      return true;
    }
  }
  return false;
}

export function adjustEditAroundImages(
  context: ImageEditContext,
  edit: TextEdit
): AdjustedEdit {
  const { text } = context;
  let start = edit.editStart;
  let end = start + edit.deletedText.length;
  let inserted = edit.insertedText;
  let caret: number | undefined;

  // A deleted image takes its line along: deleting only what was on the line
  // would leave an empty line where the image stood.
  if (
    inserted.length === 0 &&
    end > start &&
    containsImage(context, start, end) &&
    (start === 0 || text[start - 1] === NEWLINE) &&
    (end === text.length || text[end] === NEWLINE) &&
    !(start === 0 && end === text.length)
  ) {
    if (end < text.length) {
      end++;
    } else {
      start--;
    }
  }

  const imageBefore = start > 0 && context.isImageAt(start - 1);
  const imageAfter = end < text.length && context.isImageAt(end);

  if (inserted.length > 0) {
    if (imageBefore && inserted[0] !== NEWLINE) {
      inserted = NEWLINE + inserted;
    }
    if (imageAfter && inserted[inserted.length - 1] !== NEWLINE) {
      inserted += NEWLINE;
      // The caret stays at the end of what was typed, above the image.
      caret = start + inserted.length - 1;
    } else if (imageAfter && !imageBefore && inserted === NEWLINE) {
      // Enter in front of an image: a new line above it, the caret on it.
      caret = start;
    }
  } else if (end > start) {
    // A deletion that would join an image's line with its neighbour keeps the
    // line break between them.
    if (imageBefore && end < text.length && text[end] !== NEWLINE) {
      inserted = NEWLINE;
    } else if (imageAfter && start > 0 && text[start - 1] !== NEWLINE) {
      inserted = NEWLINE;
      caret = start;
    }
  }

  if (
    start === edit.editStart &&
    end === edit.editStart + edit.deletedText.length &&
    inserted === edit.insertedText
  ) {
    return caret === undefined ? { edit } : { edit, caret };
  }
  const adjusted: TextEdit = {
    editStart: start,
    deletedText: text.slice(start, end),
    insertedText: inserted,
  };
  return caret === undefined ? { edit: adjusted } : { edit: adjusted, caret };
}

export type CaretKeyAction =
  | { kind: 'select'; start: number }
  | { kind: 'move'; to: number }
  | { kind: 'delete'; start: number; end: number }
  | null;

// What Backspace does at a caret next to an image, before any deletion: select
// the image (right after it, or at the start of the line under it), or - with
// the caret in front of an image - drop an empty line above it or step to the
// end of the line above. Null when no image is involved.
export function backspaceAtImage(
  context: ImageEditContext,
  caret: number
): CaretKeyAction {
  const { text } = context;
  if (caret > 0 && context.isImageAt(caret - 1)) {
    return { kind: 'select', start: caret - 1 };
  }
  if (
    caret > 1 &&
    text[caret - 1] === NEWLINE &&
    context.isImageAt(caret - 2)
  ) {
    return { kind: 'select', start: caret - 2 };
  }
  if (caret > 0 && context.isImageAt(caret)) {
    const emptyLineAbove =
      text[caret - 1] === NEWLINE &&
      (caret === 1 || text[caret - 2] === NEWLINE);
    return emptyLineAbove
      ? { kind: 'delete', start: caret - 1, end: caret }
      : { kind: 'move', to: caret - 1 };
  }
  return null;
}

// The mirror of `backspaceAtImage` for Delete.
export function deleteForwardAtImage(
  context: ImageEditContext,
  caret: number
): CaretKeyAction {
  const { text } = context;
  if (context.isImageAt(caret)) {
    return { kind: 'select', start: caret };
  }
  if (text[caret] === NEWLINE && context.isImageAt(caret + 1)) {
    return { kind: 'select', start: caret + 1 };
  }
  if (caret > 0 && context.isImageAt(caret - 1) && text[caret] === NEWLINE) {
    const emptyLineBelow =
      caret + 1 === text.length || text[caret + 1] === NEWLINE;
    return emptyLineBelow
      ? { kind: 'delete', start: caret, end: caret + 1 }
      : { kind: 'move', to: caret + 1 };
  }
  return null;
}

// Where a block image goes for `insertImage` over [start, end): the text to
// insert (the U+FFFC with the line breaks it needs), the image's offset within
// it and where the caret lands afterwards (relative to `start`).
export function imageInsertion(
  text: string,
  start: number,
  end: number
): { insertedText: string; imageOffset: number; caretOffset: number } {
  const atLineStart = start === 0 || text[start - 1] === NEWLINE;
  const atLineEnd = end === text.length || text[end] === NEWLINE;
  const before = atLineStart ? '' : NEWLINE;
  // The caret goes to the start of the line under the image: an existing line
  // after it, or a new empty one when the image is last.
  const after = atLineEnd && end < text.length ? '' : NEWLINE;
  const insertedText = `${before}￼${after}`;
  const imageOffset = before.length;
  const caretOffset =
    after.length > 0 ? insertedText.length : insertedText.length + 1;
  return { insertedText, imageOffset, caretOffset };
}

// Pasted or inserted Markdown (already parsed) keeps block images on lines of
// their own: a line break goes in front when it starts with an image away from
// a line start, or lands right after an image; one goes after it when it ends
// with an image away from a line end, or lands right before an image.
export function padImagesForInsertion(
  parsed: ParseResult,
  text: string,
  start: number,
  end: number,
  isImageAt: (position: number) => boolean
): ParseResult {
  const { plainText, formattingRanges, blockRanges } = parsed;
  if (plainText.length === 0) {
    return parsed;
  }
  const atLineStart = start === 0 || text[start - 1] === NEWLINE;
  const atLineEnd = end === text.length || text[end] === NEWLINE;
  const imageAt = (position: number) =>
    blockRanges.some(
      (block) => block.type === 'image' && block.start === position
    );
  const prefix =
    (imageAt(0) && !atLineStart) ||
    (start > 0 && isImageAt(start - 1) && plainText[0] !== NEWLINE)
      ? NEWLINE
      : '';
  const suffix =
    (imageAt(plainText.length - 1) && !atLineEnd) ||
    (end < text.length &&
      isImageAt(end) &&
      plainText[plainText.length - 1] !== NEWLINE)
      ? NEWLINE
      : '';
  if (prefix === '' && suffix === '') {
    return parsed;
  }
  const shift = prefix.length;
  return {
    plainText: prefix + plainText + suffix,
    formattingRanges: formattingRanges.map((range) => ({
      ...range,
      start: range.start + shift,
      end: range.end + shift,
    })),
    blockRanges: blockRanges.map((block) => ({
      ...block,
      start: block.start + shift,
      end: block.end + shift,
    })),
  };
}
