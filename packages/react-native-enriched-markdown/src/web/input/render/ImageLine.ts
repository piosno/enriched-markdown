import { IMAGE_CHAR } from '../model/blocks';
import type { InputImageSource } from '../../../types/InputImages';
import type { ParagraphProjection } from './InputProjection';

// Budops fork: how a block image's line is drawn. The line holds one element
// the browser cannot edit into, and inside it the line's only text: the
// U+FFFC, hidden, so the selection mapper counts the line as one character.
// The picture is an <img>; the status text and the caption come from data
// attributes through CSS, never as text nodes, which the mapper would count.

export interface ImageRenderOptions {
  readonly sources: Readonly<Record<string, InputImageSource>>;
  readonly hiddenCaptions: ReadonlySet<string>;
  readonly onError: (url: string) => void;
}

export const NO_IMAGE_OPTIONS: ImageRenderOptions = {
  sources: {},
  hiddenCaptions: new Set(),
  onError: () => {},
};

export const IMAGE_ELEMENT_CLASS = 'enrm-image';
const PICTURE_CLASS = 'enrm-image-picture';
const CHAR_CLASS = 'enrm-image-char';

export function isImageLine(element: Element): boolean {
  return (element as HTMLElement).dataset?.block === 'image';
}

function setAttribute(
  element: Element,
  name: string,
  value: string | undefined
): void {
  if (value === undefined) {
    if (element.hasAttribute(name)) element.removeAttribute(name);
  } else if (element.getAttribute(name) !== value) {
    element.setAttribute(name, value);
  }
}

function buildImageElement(document: Document): HTMLElement {
  const figure = document.createElement('span');
  figure.className = IMAGE_ELEMENT_CLASS;
  figure.setAttribute('contenteditable', 'false');
  figure.setAttribute('role', 'img');
  const char = document.createElement('span');
  char.className = CHAR_CLASS;
  char.setAttribute('aria-hidden', 'true');
  char.appendChild(document.createTextNode(IMAGE_CHAR));
  figure.appendChild(char);
  return figure;
}

function isReusableImageElement(node: Node | null): node is HTMLElement {
  if (
    node === null ||
    node.nodeName !== 'SPAN' ||
    !(node as Element).classList.contains(IMAGE_ELEMENT_CLASS)
  ) {
    return false;
  }
  const char = (node as Element).querySelector(`.${CHAR_CLASS}`);
  return char !== null && char.textContent === IMAGE_CHAR;
}

export function patchImageLine(
  document: Document,
  line: HTMLElement,
  paragraph: ParagraphProjection,
  options: ImageRenderOptions
): void {
  let figure = line.firstChild;
  if (line.childNodes.length !== 1 || !isReusableImageElement(figure)) {
    figure = buildImageElement(document);
    line.replaceChildren(figure);
  }
  const element = figure as HTMLElement;
  const url = paragraph.image?.url ?? '';
  const alt = paragraph.image?.alt ?? '';
  const source = options.sources[url];
  const uri = source?.uri || undefined;
  const label = source?.label || undefined;
  const caption =
    alt.trim() !== '' && !options.hiddenCaptions.has(alt) ? alt : undefined;

  setAttribute(element, 'data-url', url);
  setAttribute(element, 'data-label', label);
  setAttribute(line, 'data-caption', caption);
  setAttribute(
    element,
    'aria-label',
    [alt.trim() || label, uri === undefined ? label : undefined]
      .filter((part, index, all) => part && all.indexOf(part) === index)
      .join('. ') || undefined
  );
  const ratio =
    source?.aspectRatio !== undefined && source.aspectRatio > 0
      ? String(source.aspectRatio)
      : '4 / 3';
  if (element.style.getPropertyValue('--enrm-image-ratio') !== ratio) {
    element.style.setProperty('--enrm-image-ratio', ratio);
  }

  let picture = element.querySelector<HTMLImageElement>(`img.${PICTURE_CLASS}`);
  if (uri === undefined) {
    picture?.remove();
    setAttribute(element, 'data-state', 'placeholder');
    return;
  }
  if (picture === null) {
    picture = document.createElement('img');
    picture.className = PICTURE_CLASS;
    picture.alt = '';
    picture.draggable = false;
    picture.decoding = 'async';
    picture.addEventListener('load', () => {
      picture!
        .closest(`.${IMAGE_ELEMENT_CLASS}`)
        ?.setAttribute('data-state', 'loaded');
    });
    picture.addEventListener('error', () => {
      const owner = picture!.closest<HTMLElement>(`.${IMAGE_ELEMENT_CLASS}`);
      owner?.setAttribute('data-state', 'error');
      const failed = owner?.dataset.url;
      if (failed !== undefined) options.onError(failed);
    });
    element.insertBefore(picture, element.firstChild);
  }
  if (picture.getAttribute('src') !== uri) {
    setAttribute(element, 'data-state', 'loading');
    picture.src = uri;
  }
}

export function imageLineCss(inputClass: string): string {
  const root = `.${inputClass}`;
  return `
${root} [data-block="image"] {
  padding-block: 4px;
}
${root} [data-block="image"][data-caption]::after {
  content: attr(data-caption);
  display: block;
  max-width: var(--enrm-image-max-width, 100%);
  margin-top: 4px;
  font-size: var(--enrm-image-caption-size, 13px);
  line-height: 1.35;
  color: var(--enrm-image-caption-color, #6b7280);
  white-space: pre-wrap;
  pointer-events: none;
}
${root} .${IMAGE_ELEMENT_CLASS} {
  position: relative;
  display: inline-block;
  vertical-align: top;
  width: 100%;
  max-width: var(--enrm-image-max-width, 100%);
  border-radius: var(--enrm-image-radius, 8px);
  overflow: hidden;
  cursor: pointer;
  user-select: none;
  -webkit-user-select: none;
  outline-offset: 2px;
}
${root} .${IMAGE_ELEMENT_CLASS}[data-state="placeholder"],
${root} .${IMAGE_ELEMENT_CLASS}[data-state="loading"],
${root} .${IMAGE_ELEMENT_CLASS}[data-state="error"] {
  aspect-ratio: var(--enrm-image-ratio, 4 / 3);
  max-height: var(--enrm-image-max-height, 320px);
  background: var(--enrm-image-placeholder, #eef0f3);
}
${root} .${IMAGE_ELEMENT_CLASS}[data-selected] {
  outline: 2px solid var(--enrm-image-selected, #2563eb);
}
${root} .${PICTURE_CLASS} {
  display: block;
  width: 100%;
  max-height: var(--enrm-image-max-height, 320px);
  object-fit: contain;
  background: var(--enrm-image-placeholder, #eef0f3);
}
${root} .${IMAGE_ELEMENT_CLASS}[data-state="loading"] .${PICTURE_CLASS},
${root} .${IMAGE_ELEMENT_CLASS}[data-state="error"] .${PICTURE_CLASS} {
  position: absolute;
  inset: 0;
  height: 100%;
  opacity: 0;
}
${root} .${CHAR_CLASS} {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip-path: inset(50%);
  white-space: nowrap;
}
/* A placeholder (no picture, or one that failed): an image mark over the
   status text, centred. */
${root} .${IMAGE_ELEMENT_CLASS}:not([data-state="loaded"])::before {
  content: '';
  position: absolute;
  left: 50%;
  top: 50%;
  width: 28px;
  height: 28px;
  transform: translate(-50%, calc(-50% - 12px));
  background: var(--enrm-image-label-color, #4b5563);
  opacity: 0.7;
  -webkit-mask: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='black' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'%3E%3Crect x='3' y='3' width='18' height='18' rx='2'/%3E%3Ccircle cx='9' cy='9' r='2'/%3E%3Cpath d='m21 15-3.1-3.1a2 2 0 0 0-2.8 0L6 21'/%3E%3C/svg%3E") center / contain no-repeat;
  mask: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='black' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'%3E%3Crect x='3' y='3' width='18' height='18' rx='2'/%3E%3Ccircle cx='9' cy='9' r='2'/%3E%3Cpath d='m21 15-3.1-3.1a2 2 0 0 0-2.8 0L6 21'/%3E%3C/svg%3E") center / contain no-repeat;
  pointer-events: none;
}
${root} .${IMAGE_ELEMENT_CLASS}:not([data-state="loaded"])[data-label]::after {
  content: attr(data-label);
  position: absolute;
  left: 8px;
  right: 8px;
  top: calc(50% + 12px);
  text-align: center;
  font-size: 13px;
  line-height: 1.35;
  color: var(--enrm-image-label-color, #4b5563);
  pointer-events: none;
}
/* A picture with a status (still uploading): a strip along its bottom. */
${root} .${IMAGE_ELEMENT_CLASS}[data-state="loaded"][data-label]::after {
  content: attr(data-label);
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  padding: 4px 8px;
  font-size: 12px;
  line-height: 1.35;
  color: #fff;
  background: rgba(17, 24, 39, 0.6);
  pointer-events: none;
}
`;
}
