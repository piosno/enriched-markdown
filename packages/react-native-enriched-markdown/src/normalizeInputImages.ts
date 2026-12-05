import { processColor } from 'react-native';
import type {
  NativeInputImageSource,
  NativeInputImageStyle,
} from './EnrichedMarkdownTextInputNativeComponent';
import {
  INPUT_IMAGE_STYLE_DEFAULTS,
  type InputImageSources,
  type InputImageStyle,
} from './types/InputImages';

/** The map of the public prop as the array codegen can carry. */
export function normalizeInputImageSources(
  sources: InputImageSources | undefined
): NativeInputImageSource[] | undefined {
  if (sources === undefined) {
    return undefined;
  }
  return Object.entries(sources).map(([url, source]) => ({
    url,
    uri: source.uri ?? '',
    label: source.label ?? '',
    aspectRatio:
      source.aspectRatio !== undefined &&
      Number.isFinite(source.aspectRatio) &&
      source.aspectRatio > 0
        ? source.aspectRatio
        : 0,
    cardTitle: source.card?.title ?? '',
    cardSubtitle: source.card?.subtitle ?? '',
  }));
}

/** Always complete, colors processed, so native code reads no optionals. */
export function normalizeInputImageStyle(
  style: InputImageStyle | undefined
): NativeInputImageStyle {
  const d = INPUT_IMAGE_STYLE_DEFAULTS;
  return {
    maxHeight: style?.maxHeight ?? d.maxHeight,
    borderRadius: style?.borderRadius ?? d.borderRadius,
    placeholderColor: processColor(
      style?.placeholderColor ?? d.placeholderColor
    )!,
    labelColor: processColor(style?.labelColor ?? d.labelColor)!,
    captionColor: processColor(style?.captionColor ?? d.captionColor)!,
    captionFontSize: style?.captionFontSize ?? d.captionFontSize,
    selectedBorderColor: processColor(
      style?.selectedBorderColor ?? d.selectedBorderColor
    )!,
    cardBackgroundColor: processColor(
      style?.cardBackgroundColor ?? d.cardBackgroundColor
    )!,
    cardBorderColor: processColor(
      style?.cardBorderColor ?? d.cardBorderColor
    )!,
    cardTitleColor: processColor(style?.cardTitleColor ?? d.cardTitleColor)!,
  };
}
