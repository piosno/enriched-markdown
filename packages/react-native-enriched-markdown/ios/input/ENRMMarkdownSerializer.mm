#import "ENRMMarkdownSerializer.h"

static NSString *openingDelimiterForType(ENRMInputStyleType type)
{
  switch (type) {
    case ENRMInputStyleTypeStrong:
      return @"**";
    case ENRMInputStyleTypeEmphasis:
      return @"*";
    case ENRMInputStyleTypeUnderline:
      return @"_";
    case ENRMInputStyleTypeStrikethrough:
      return @"~~";
    case ENRMInputStyleTypeLink:
      return @"[";
    case ENRMInputStyleTypeSpoiler:
      return @"||";
    default:
      return @"";
  }
}

static NSString *closingDelimiterForType(ENRMInputStyleType type, NSString *url)
{
  switch (type) {
    case ENRMInputStyleTypeStrong:
      return @"**";
    case ENRMInputStyleTypeEmphasis:
      return @"*";
    case ENRMInputStyleTypeUnderline:
      return @"_";
    case ENRMInputStyleTypeStrikethrough:
      return @"~~";
    case ENRMInputStyleTypeLink:
      return [NSString stringWithFormat:@"](%@)", url ?: @""];
    case ENRMInputStyleTypeSpoiler:
      return @"||";
    default:
      return @"";
  }
}

/// Lower value = outermost wrapper. Font styles wrap around structural styles (link).
static int nestingPriorityForType(ENRMInputStyleType type)
{
  switch (type) {
    case ENRMInputStyleTypeEmphasis:
      return 0;
    case ENRMInputStyleTypeStrong:
      return 1;
    case ENRMInputStyleTypeUnderline:
      return 2;
    case ENRMInputStyleTypeStrikethrough:
      return 3;
    case ENRMInputStyleTypeSpoiler:
      return 4;
    case ENRMInputStyleTypeLink:
      return 5;
    default:
      return 99;
  }
}

typedef struct {
  NSUInteger position;
  BOOL isOpening;
  ENRMInputStyleType type;
  NSString *__unsafe_unretained url;
} BoundaryEvent;

static int compareBoundaryEvents(const void *first, const void *second)
{
  const BoundaryEvent *eventA = (const BoundaryEvent *)first;
  const BoundaryEvent *eventB = (const BoundaryEvent *)second;

  if (eventA->position != eventB->position) {
    return eventA->position < eventB->position ? -1 : 1;
  }
  // Closing events before opening events at the same position
  if (eventA->isOpening != eventB->isOpening) {
    return eventA->isOpening ? 1 : -1;
  }
  // Among openings: outer first (lower priority emitted first)
  // Among closings: inner first (higher priority emitted first) — LIFO order
  int priorityA = nestingPriorityForType(eventA->type);
  int priorityB = nestingPriorityForType(eventB->type);
  if (eventA->isOpening) {
    return priorityA - priorityB;
  } else {
    return priorityB - priorityA;
  }
}

static NSCharacterSet *whitespaceSet(void)
{
  static NSCharacterSet *set;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    // Budops fork: a block image's U+FFFC is never wrapped in a style's delimiters either.
    NSMutableCharacterSet *trimmed = [[NSCharacterSet whitespaceAndNewlineCharacterSet] mutableCopy];
    [trimmed addCharactersInRange:NSMakeRange(kENRMImageCharacter, 1)];
    set = [trimmed copy];
  });
  return set;
}

static BOOL hasBalancedParentheses(NSString *url)
{
  NSInteger depth = 0;
  for (NSUInteger index = 0; index < url.length; index++) {
    unichar character = [url characterAtIndex:index];
    if (character == '(') {
      depth++;
    } else if (character == ')' && --depth < 0) {
      return NO;
    }
  }
  return depth == 0;
}

// A bare destination ends at the first whitespace and at an unbalanced ")", so
// a url carrying either goes in angle brackets, where "<" and ">" need escaping
// as well. A literal "\" is doubled first, and line endings are percent-encoded:
// no destination form admits them (mirrors the web serializer).
static NSString *linkDestination(NSString *url)
{
  NSString *escaped = [url stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
  escaped = [escaped stringByReplacingOccurrencesOfString:@"\r" withString:@"%0D"];
  escaped = [escaped stringByReplacingOccurrencesOfString:@"\n" withString:@"%0A"];
  BOOL hasWhitespace =
      [escaped rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound;
  if (!hasWhitespace && hasBalancedParentheses(escaped)) {
    return escaped;
  }
  escaped = [escaped stringByReplacingOccurrencesOfString:@"<" withString:@"\\<"];
  escaped = [escaped stringByReplacingOccurrencesOfString:@">" withString:@"\\>"];
  return [NSString stringWithFormat:@"<%@>", escaped];
}

NSString *ENRMImageMarkdown(NSString *url, NSString *alt)
{
  NSMutableString *line = [NSMutableString stringWithString:alt ?: @""];
  for (NSString *character in @[ @"[", @"]", @"\r", @"\n" ]) {
    [line replaceOccurrencesOfString:character withString:@" " options:0 range:NSMakeRange(0, line.length)];
  }
  return [NSString stringWithFormat:@"![%@](%@)", line, linkDestination(url ?: @"")];
}

static NSString *withoutImageCharacters(NSString *text)
{
  if ([text rangeOfString:@"\uFFFC"].location == NSNotFound) {
    return text;
  }
  return [text stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""];
}

/// Split formatting ranges at every line break so each line gets its own
/// delimiters. Block prefixes ("- ", "# ") attach per line, so a span that
/// crosses a newline crosses a block boundary: "- **One\n- Two**" re-parses as
/// two items with literal asterisks. Inside a single paragraph the split is
/// harmless — "**a**\n**b**" renders the same as "**a\nb**".
static NSArray<ENRMFormattingRange *> *splitRangesAtLineBreaks(NSArray<ENRMFormattingRange *> *ranges, NSString *text)
{
  NSMutableArray<ENRMFormattingRange *> *result = [NSMutableArray arrayWithCapacity:ranges.count];

  NSUInteger textLength = text.length;

  for (ENRMFormattingRange *formattingRange in ranges) {
    NSUInteger rangeStart = MIN(formattingRange.range.location, textLength);
    NSUInteger rangeEnd = MIN(NSMaxRange(formattingRange.range), textLength);

    NSUInteger segStart = rangeStart;
    while (segStart < rangeEnd) {
      NSRange newline = [text rangeOfString:@"\n"
                                    options:NSLiteralSearch
                                      range:NSMakeRange(segStart, rangeEnd - segStart)];
      NSUInteger segEnd = newline.location == NSNotFound ? rangeEnd : newline.location;

      if (segEnd > segStart) {
        [result addObject:[ENRMFormattingRange rangeWithType:formattingRange.type
                                                       range:NSMakeRange(segStart, segEnd - segStart)
                                                         url:formattingRange.url]];
      }

      segStart = segEnd + 1;
    }
  }

  return result;
}

@implementation ENRMMarkdownSerializer

+ (NSString *)serializePlainText:(NSString *)text ranges:(NSArray<ENRMFormattingRange *> *)ranges
{
  if (ranges.count == 0) {
    return text;
  }

  NSArray<ENRMFormattingRange *> *splitRanges = splitRangesAtLineBreaks(ranges, text);

  NSUInteger textLength = text.length;
  NSUInteger eventCount = splitRanges.count * 2;

  BoundaryEvent *events = (BoundaryEvent *)malloc(sizeof(BoundaryEvent) * eventCount);
  if (!events)
    return text;

  NSCharacterSet *ws = whitespaceSet();
  NSUInteger eventIndex = 0;
  for (ENRMFormattingRange *formattingRange in splitRanges) {
    NSUInteger start = MIN(formattingRange.range.location, textLength);
    NSUInteger end = MIN(NSMaxRange(formattingRange.range), textLength);

    while (start < end && [ws characterIsMember:[text characterAtIndex:start]]) {
      start++;
    }
    while (end > start && [ws characterIsMember:[text characterAtIndex:end - 1]]) {
      end--;
    }

    if (start >= end) {
      continue;
    }

    events[eventIndex++] = (BoundaryEvent){
        .position = start,
        .isOpening = YES,
        .type = formattingRange.type,
        .url = formattingRange.url,
    };
    events[eventIndex++] = (BoundaryEvent){
        .position = end,
        .isOpening = NO,
        .type = formattingRange.type,
        .url = formattingRange.url,
    };
  }

  qsort(events, eventIndex, sizeof(BoundaryEvent), compareBoundaryEvents);

  NSMutableString *markdown = [NSMutableString stringWithCapacity:textLength + eventCount * 4];
  NSUInteger lastPosition = 0;

  for (NSUInteger currentEvent = 0; currentEvent < eventIndex; currentEvent++) {
    BoundaryEvent event = events[currentEvent];
    NSUInteger position = MIN(event.position, textLength);

    if (position > lastPosition) {
      [markdown appendString:[text substringWithRange:NSMakeRange(lastPosition, position - lastPosition)]];
      lastPosition = position;
    }

    if (event.isOpening) {
      [markdown appendString:openingDelimiterForType(event.type)];
    } else {
      [markdown appendString:closingDelimiterForType(event.type, event.url)];
    }
  }

  if (lastPosition < textLength) {
    [markdown appendString:[text substringFromIndex:lastPosition]];
  }

  free(events);
  return markdown;
}

+ (NSString *)serializePlainText:(NSString *)text
                          ranges:(NSArray<ENRMFormattingRange *> *)ranges
                     blockRanges:(NSArray<ENRMBlockRange *> *)blockRanges
             blockPrefixProvider:(NSString *_Nullable (^_Nullable)(ENRMBlockRange *blockRange))prefixProvider
{
  return [self serializePlainText:text
                           ranges:ranges
                      blockRanges:blockRanges
              blockPrefixProvider:prefixProvider
                blockLineProvider:nil];
}

+ (NSString *)serializePlainText:(NSString *)text
                          ranges:(NSArray<ENRMFormattingRange *> *)ranges
                     blockRanges:(NSArray<ENRMBlockRange *> *)blockRanges
             blockPrefixProvider:(NSString *_Nullable (^_Nullable)(ENRMBlockRange *blockRange))prefixProvider
               blockLineProvider:(NSString *_Nullable (^_Nullable)(ENRMBlockRange *blockRange))lineProvider
{
  NSString *inlineMarkdown = [self serializePlainText:text ranges:ranges];
  BOOL hasImageCharacters = [text rangeOfString:@"\uFFFC"].location != NSNotFound;

  if (blockRanges.count == 0 || (prefixProvider == nil && (lineProvider == nil || !hasImageCharacters))) {
    return withoutImageCharacters(inlineMarkdown);
  }

  // Block prefixes attach per line. Inline serialization only inserts inline
  // delimiters (never newlines), so the serialized output has the same line
  // count as the plain text — we map a block's plain-text range to line indices
  // and prefix the corresponding serialized lines.
  NSArray<NSString *> *plainLines = [text componentsSeparatedByString:@"\n"];
  NSMutableArray<NSString *> *markdownLines = [[inlineMarkdown componentsSeparatedByString:@"\n"] mutableCopy];

  // Inline ranges are split at every newline, so delimiters never cross one and
  // the line partition is preserved.
  // If this ever breaks, prefixes would land on the wrong lines. Contract on
  // both platforms: assert in debug, log and fall back to inline-only output in
  // release — a library must not crash the host app over lost block prefixes.
  NSCAssert(plainLines.count == markdownLines.count,
            @"Block serialization line-count invariant violated: plain=%lu markdown=%lu",
            (unsigned long)plainLines.count, (unsigned long)markdownLines.count);
  if (plainLines.count != markdownLines.count) {
    NSLog(@"[EnrichedMarkdown] Block serialization line-count invariant violated: plain=%lu markdown=%lu",
          (unsigned long)plainLines.count, (unsigned long)markdownLines.count);
    return withoutImageCharacters(inlineMarkdown);
  }

  NSMutableArray<NSNumber *> *lineStartOffsets = [NSMutableArray arrayWithCapacity:plainLines.count];
  NSUInteger runningOffset = 0;
  for (NSString *line in plainLines) {
    [lineStartOffsets addObject:@(runningOffset)];
    runningOffset += line.length + 1; // +1 for the '\n' separator
  }

  // Budops fork: lines a block writes whole (block images); every other U+FFFC
  // is dropped.
  NSMutableIndexSet *wholeLines = [NSMutableIndexSet indexSet];
  if (lineProvider != nil && hasImageCharacters) {
    for (ENRMBlockRange *blockRange in blockRanges) {
      NSUInteger blockStart = blockRange.range.location;
      if (blockStart >= text.length || [text characterAtIndex:blockStart] != kENRMImageCharacter) {
        continue;
      }
      NSString *line = lineProvider(blockRange);
      if (line == nil) {
        continue;
      }
      for (NSUInteger lineIndex = 0; lineIndex < plainLines.count; lineIndex++) {
        NSUInteger lineStart = lineStartOffsets[lineIndex].unsignedIntegerValue;
        if (blockStart >= lineStart && blockStart < lineStart + plainLines[lineIndex].length) {
          markdownLines[lineIndex] = line;
          [wholeLines addIndex:lineIndex];
          break;
        }
      }
    }
    for (NSUInteger lineIndex = 0; lineIndex < markdownLines.count; lineIndex++) {
      if (![wholeLines containsIndex:lineIndex]) {
        markdownLines[lineIndex] = withoutImageCharacters(markdownLines[lineIndex]);
      }
    }
  } else if (hasImageCharacters) {
    for (NSUInteger lineIndex = 0; lineIndex < markdownLines.count; lineIndex++) {
      markdownLines[lineIndex] = withoutImageCharacters(markdownLines[lineIndex]);
    }
  }

  for (ENRMBlockRange *blockRange in blockRanges) {
    NSString *prefix = prefixProvider != nil ? prefixProvider(blockRange) : nil;
    if (prefix.length == 0) {
      continue;
    }

    NSUInteger blockStart = blockRange.range.location;
    NSUInteger blockEnd = NSMaxRange(blockRange.range);
    BOOL isZeroLength = blockRange.range.length == 0;
    BOOL isListItem = ENRMBlockTypeIsListItem(blockRange.type);

    for (NSUInteger lineIndex = 0; lineIndex < plainLines.count; lineIndex++) {
      NSUInteger lineStart = lineStartOffsets[lineIndex].unsignedIntegerValue;
      NSUInteger lineEnd = lineStart + plainLines[lineIndex].length;
      BOOL overlaps = isZeroLength ? (lineStart == blockStart) : (lineEnd >= blockStart && lineStart < blockEnd);
      if (overlaps && ![wholeLines containsIndex:lineIndex]) {
        // A marker-only list line ("- " with no content) re-parses as a setext
        // underline for the previous line; emit an empty list line bare. An
        // empty "# " heading is valid ATX and keeps its prefix.
        if (isListItem && plainLines[lineIndex].length == 0) {
          continue;
        }
        markdownLines[lineIndex] = [prefix stringByAppendingString:markdownLines[lineIndex]];
      }
    }
  }

  return [markdownLines componentsJoinedByString:@"\n"];
}

@end
