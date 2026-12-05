import type { ColorValue } from 'react-native';

/**
 * What the input shows for a block image (a line holding only `![alt](url)`),
 * looked up by the image's Markdown `url`. The input never loads the Markdown
 * url itself: an image without a source shows a placeholder.
 */
export interface InputImageSource {
  /** The picture to show: http(s), blob:, file: or data: uri. */
  uri?: string;
  /**
   * A short status text: drawn on the placeholder when there is no `uri`, or
   * as a strip over the picture when there is one.
   */
  label?: string;
  /** Width / height, when known before the picture loads. */
  aspectRatio?: number;
  /**
   * Budops fork: draw the image as a compact card (a link preview, as in Apple
   * Notes) instead of a picture as wide as the line: `title` on one line, the
   * `subtitle` (a domain) under it and `uri` as a small square thumbnail on the
   * right; without `uri` the square shows a link mark. The alt caption and the
   * status label are not drawn on a card.
   */
  card?: InputImageCard;
}

export interface InputImageCard {
  title: string;
  subtitle?: string;
}

export type InputImageSources = Readonly<Record<string, InputImageSource>>;

export interface InputImageStyle {
  /** The tallest an image may be drawn, in points. @default 320 */
  maxHeight?: number;
  /** The widest an image may be drawn on the web, in pixels; native draws images the field's width. */
  maxWidth?: number;
  /** @default 8 */
  borderRadius?: number;
  /** Background of the placeholder. */
  placeholderColor?: ColorValue;
  /** Status text (`label`). */
  labelColor?: ColorValue;
  /** The caption (`alt`) drawn under the image. */
  captionColor?: ColorValue;
  /** @default 13 */
  captionFontSize?: number;
  /** Outline of a selected image. */
  selectedBorderColor?: ColorValue;
  /** Budops fork: background of a card (`InputImageSource.card`). */
  cardBackgroundColor?: ColorValue;
  /** Budops fork: hairline around a card. */
  cardBorderColor?: ColorValue;
  /** Budops fork: a card's title; its subtitle takes `captionColor`. */
  cardTitleColor?: ColorValue;
}

/** A tap or click on a block image; the input selects the image first. */
export interface InputImagePressEvent {
  url: string;
  alt: string;
  /** The image's position in the plain text (its U+FFFC). */
  start: number;
}

export interface InputImageErrorEvent {
  url: string;
}

/**
 * The block image the selection is exactly on, as `onChangeState` reports it.
 * `url`, `alt` are `""` and `start` is `-1` when no image is selected.
 */
export interface ImageState {
  isActive: boolean;
  url: string;
  alt: string;
  start: number;
}

export const INPUT_IMAGE_STYLE_DEFAULTS = {
  maxHeight: 320,
  borderRadius: 8,
  placeholderColor: '#EEF0F3',
  labelColor: '#4B5563',
  captionColor: '#6B7280',
  captionFontSize: 13,
  selectedBorderColor: '#2563EB',
  cardBackgroundColor: '#FFFFFF',
  cardBorderColor: '#D1D5DB',
  cardTitleColor: '#111827',
} as const;

/** Budops fork: the height of a card, its thumbnail side and its padding, in points. */
export const INPUT_IMAGE_CARD = { height: 64, thumbnail: 48, padding: 8 } as const;

/** The object replacement character a block image occupies in the plain text. */
export const IMAGE_CHARACTER = '￼';
