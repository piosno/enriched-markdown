#import "ENRMInputParser.h"
#import "ENRMFormattingRange.h"
#import "ENRMInputRemend.h"
#include "enrmrkd.h"
#include <algorithm>
#include <string>
#include <vector>

@interface ENRMParseResult ()
@property (nonatomic, strong, readwrite) NSString *plainText;
@property (nonatomic, strong, readwrite) NSArray<ENRMFormattingRange *> *formattingRanges;
@property (nonatomic, strong, readwrite) NSArray<ENRMBlockRange *> *blockRanges;
@end

@implementation ENRMParseResult
@end

// Budops fork: a block image found in the raw Markdown.
@interface ENRMRawBlockImage : NSObject
/// The image's raw line (spaces included), without its line ending.
@property (nonatomic, assign) NSRange lineRange;
/// The image's closing ")": the one character of the line that stays.
@property (nonatomic, assign) NSUInteger survivor;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, copy) NSString *alt;
@end

@implementation ENRMRawBlockImage
@end

namespace {

static const size_t kByteOffsetUnset = SIZE_MAX;

struct SpanTypeMapping {
  ENRMRKD_SPANTYPE md4cType;
  ENRMInputStyleType styleType;
};

static const SpanTypeMapping kSupportedSpans[] = {
    {ENRMRKD_SPAN_STRONG, ENRMInputStyleTypeStrong}, {ENRMRKD_SPAN_EM, ENRMInputStyleTypeEmphasis},
    {ENRMRKD_SPAN_U, ENRMInputStyleTypeUnderline},   {ENRMRKD_SPAN_DEL, ENRMInputStyleTypeStrikethrough},
    {ENRMRKD_SPAN_A, ENRMInputStyleTypeLink},        {ENRMRKD_SPAN_SPOILER, ENRMInputStyleTypeSpoiler},
};
static const size_t kSupportedSpanCount = sizeof(kSupportedSpans) / sizeof(kSupportedSpans[0]);

static bool isSupportedSpan(ENRMRKD_SPANTYPE md4cType, ENRMInputStyleType &outStyleType)
{
  for (size_t index = 0; index < kSupportedSpanCount; index++) {
    if (kSupportedSpans[index].md4cType == md4cType) {
      outStyleType = kSupportedSpans[index].styleType;
      return true;
    }
  }
  return false;
}

// Block-type mapping mirrors kSupportedSpans for the inline pipeline. A block
// handler extends recognition by adding its md4c block here and, if leveled,
// reading its detail in resolveBlockLevel below. ENRMRKD_BLOCK_P maps to the
// implicit Paragraph default and produces no stored block range.
struct BlockTypeMapping {
  ENRMRKD_BLOCKTYPE md4cType;
  ENRMInputBlockType blockType;
};

static const BlockTypeMapping kSupportedBlocks[] = {
    {ENRMRKD_BLOCK_P, ENRMInputBlockTypeParagraph},
    // ENRMRKD_BLOCK_H maps to a representative heading type; onEnterBlock resolves the
    // level (via resolveBlockLevel) and rewrites the type to the level-specific
    // ENRMInputBlockTypeHeadingN.
    {ENRMRKD_BLOCK_H, ENRMInputBlockTypeHeading1},
};
static const size_t kSupportedBlockCount = sizeof(kSupportedBlocks) / sizeof(kSupportedBlocks[0]);

static bool isSupportedBlock(ENRMRKD_BLOCKTYPE md4cType, ENRMInputBlockType &outBlockType)
{
  for (size_t index = 0; index < kSupportedBlockCount; index++) {
    if (kSupportedBlocks[index].md4cType == md4cType) {
      outBlockType = kSupportedBlocks[index].blockType;
      return true;
    }
  }
  return false;
}

// Per-block integer payload (heading level, list depth). md4c exposes this in
// the block's ENRMRKD_BLOCK_*_DETAIL struct. Headings read ENRMRKD_BLOCK_H_DETAIL.level
// (1-6); other blocks have no level and return 0.
static NSInteger resolveBlockLevel(ENRMRKD_BLOCKTYPE blockType, void *detail)
{
  if (blockType == ENRMRKD_BLOCK_H && detail) {
    return (NSInteger)(static_cast<ENRMRKD_BLOCK_H_DETAIL *>(detail)->level);
  }
  return 0;
}

struct InlineSpanInfo {
  ENRMInputStyleType type;
  size_t openingDelimiterByteOffset;
  size_t contentStartByteOffset = kByteOffsetUnset;
  size_t contentEndByteOffset = kByteOffsetUnset;
  std::string linkURL;
};

struct BlockInfo {
  ENRMInputBlockType type;
  NSInteger level;
  size_t contentStartByteOffset = kByteOffsetUnset;
  size_t contentEndByteOffset = kByteOffsetUnset;
};

// Budops fork: an image span (`![alt](url)`) md4c reported. md4c emits no
// offsets for spans, so a byte inside the image's own syntax (its first alt
// text byte, else its url when md4c points into the buffer) anchors it to its
// line; whether it stands alone on that line is decided from the callbacks
// around it (see onEnterSpan / settlePendingImage).
struct ImageSpanInfo {
  std::string src;
  std::string alt;
  // The first alt text byte; the url's when the alt is empty (a reference
  // image's url points at its definition, so the alt comes first).
  size_t altByteOffset = kByteOffsetUnset;
  size_t srcByteOffset = kByteOffsetUnset;
  // Could still be a block image: first on its line, outside styles, in a
  // paragraph (or a later line of a list item), no title, one-line alt.
  bool candidate = false;
  // Nothing but a line break or the end of its block follows it.
  bool confirmed = false;
};

struct ParseContext {
  const char *buffer;
  size_t bufferLength;
  size_t originalLength;
  std::vector<InlineSpanInfo> openStack;
  std::vector<InlineSpanInfo> resolved;
  std::vector<BlockInfo> openBlockStack;
  std::vector<BlockInfo> resolvedBlocks;
  std::vector<size_t> textStartOffsets;
  // Byte offsets of backslashes md4c resolved as escape sequences (the '\' of "\*"),
  // stripped from the plain text alongside inline/block delimiters.
  std::vector<size_t> escapeByteOffsets;
  size_t lastTextEnd = 0;
  // Open list containers, innermost last (true = ordered). An item's depth is
  // the stack size - 1 and its type the innermost container's; md4c carries no
  // per-item depth, so both derive from the open UL/OL ancestors.
  std::vector<bool> listContainerStack;

  // Budops fork: block image detection. md4c joins lines separated by one
  // newline into one paragraph, so "text\n![a](u)\ntext" is one paragraph with
  // the image between two soft breaks; the image counts as a block when it is
  // the only thing on its line.
  std::vector<ImageSpanInfo> images;
  std::vector<ENRMRKD_BLOCKTYPE> md4cBlockStack;
  int imageDepth = 0;
  size_t openImage = SIZE_MAX;
  // An image that just closed, waiting for what follows it.
  size_t pendingImage = SIZE_MAX;
  // No inline content yet on the current line of the current block.
  bool atLineStart = true;
  // The innermost block has had inline content.
  bool blockHasInline = false;
  int listItemDepth = 0;
};

// Budops fork: decides the image waiting for what follows it - a line break or
// the end of its block (`followedByBreak`) keeps it a block image candidate;
// anything else on its line makes it an inline image.
static void settlePendingImage(ParseContext *context, bool followedByBreak)
{
  if (context->pendingImage == SIZE_MAX) {
    return;
  }
  ImageSpanInfo &image = context->images[context->pendingImage];
  image.confirmed = followedByBreak && image.candidate;
  context->pendingImage = SIZE_MAX;
}

static std::string attributeText(const ENRMRKD_ATTRIBUTE &attribute)
{
  if (!attribute.text || attribute.size == 0) {
    return {};
  }
  return std::string(attribute.text, attribute.size);
}

static std::vector<NSUInteger> buildByteToUTF16Map(const char *utf8, size_t byteLength)
{
  std::vector<NSUInteger> map(byteLength + 1, 0);
  NSUInteger utf16Index = 0;
  size_t byteIndex = 0;

  while (byteIndex < byteLength) {
    unsigned char leadByte = (unsigned char)utf8[byteIndex];
    size_t sequenceLength;

    if (leadByte < 0x80) {
      sequenceLength = 1;
    } else if ((leadByte & 0xE0) == 0xC0) {
      sequenceLength = 2;
    } else if ((leadByte & 0xF0) == 0xE0) {
      sequenceLength = 3;
    } else {
      sequenceLength = 4;
    }

    for (size_t offset = 0; offset < sequenceLength && (byteIndex + offset) <= byteLength; offset++) {
      map[byteIndex + offset] = utf16Index;
    }

    // 4-byte UTF-8 sequences encode codepoints above U+FFFF, which need a surrogate pair in UTF-16
    utf16Index += (sequenceLength == 4) ? 2 : 1;
    byteIndex += sequenceLength;
  }

  map[byteLength] = utf16Index;
  return map;
}

static inline NSUInteger mapByteOffset(const std::vector<NSUInteger> &map, size_t offset, size_t maxOffset)
{
  return map[std::min(offset, maxOffset)];
}

static size_t closingDelimiterEndByte(const ParseContext &context, const InlineSpanInfo &span)
{
  size_t position = span.contentEndByteOffset;

  if (span.type == ENRMInputStyleTypeLink) {
    while (position < context.bufferLength && context.buffer[position] != ')') {
      position++;
    }
    return (position < context.bufferLength) ? position + 1 : position;
  }

  // Markdown delimiter bytes occupy the gap between content end and the next emitted text run
  // (md4c never emits syntax bytes as text). Anchoring here — rather than adding a
  // fixed per-type length — keeps stacked closers of co-terminating spans (e.g.
  // "***", "**~~x~~**") from overlapping and leaking a trailing marker.
  auto next = std::lower_bound(context.textStartOffsets.begin(), context.textStartOffsets.end(), position);
  return (next != context.textStartOffsets.end()) ? *next : context.bufferLength;
}

// Block tracking. md4c's enter_block gives no byte offset, so a block's content
// range is bounded by the text spans it encloses: onText records the first/last
// text offset into the currently open block(s). On leave_block the block is
// resolved with whatever text range it accumulated; empty blocks (no text) are
// discarded later when building results.
static int onEnterBlock(ENRMRKD_BLOCKTYPE blockType, void *detail, void *userdata)
{
  auto *context = static_cast<ParseContext *>(userdata);

  settlePendingImage(context, true);
  context->md4cBlockStack.push_back(blockType);
  context->atLineStart = true;
  context->blockHasInline = false;
  if (blockType == ENRMRKD_BLOCK_LI) {
    context->listItemDepth++;
  }

  // List nesting is tracked by the container stack, not stored as its own
  // block: the UL/OL container only frames the items that read it.
  if (blockType == ENRMRKD_BLOCK_UL || blockType == ENRMRKD_BLOCK_OL) {
    context->listContainerStack.push_back(blockType == ENRMRKD_BLOCK_OL);
    return 0;
  }

  // Tag the item itself, not its inner paragraph: md4c emits ENRMRKD_BLOCK_P inside
  // items only for *loose* lists, so a tight list has no paragraph to tag. The
  // item's range is clipped back to its own first line when building results.
  if (blockType == ENRMRKD_BLOCK_LI) {
    BlockInfo blockInfo;
    BOOL ordered = !context->listContainerStack.empty() && context->listContainerStack.back();
    blockInfo.type = ordered ? ENRMInputBlockTypeOrderedListItem : ENRMInputBlockTypeUnorderedListItem;
    // Clamp to the shared max depth (matches Android's parser): markdown can
    // nest deeper than the editor represents, and downstream metadata passes
    // size their counters by kENRMMaxListDepth.
    blockInfo.level = context->listContainerStack.empty()
                          ? 0
                          : MIN((NSInteger)context->listContainerStack.size() - 1, kENRMMaxListDepth);
    context->openBlockStack.push_back(blockInfo);
    return 0;
  }

  ENRMInputBlockType mappedType;
  if (!isSupportedBlock(blockType, mappedType)) {
    return 0;
  }

  BlockInfo blockInfo;
  blockInfo.level = resolveBlockLevel(blockType, detail);
  // Headings share one md4c block type but split into six ENRMInputBlockTypes by
  // level; map the resolved level onto the concrete heading type.
  blockInfo.type = (blockType == ENRMRKD_BLOCK_H) ? ENRMBlockTypeForHeadingLevel(blockInfo.level) : mappedType;
  context->openBlockStack.push_back(blockInfo);
  return 0;
}

static int onLeaveBlock(ENRMRKD_BLOCKTYPE blockType, void *, void *userdata)
{
  auto *context = static_cast<ParseContext *>(userdata);

  settlePendingImage(context, true);
  if (!context->md4cBlockStack.empty()) {
    context->md4cBlockStack.pop_back();
  }
  if (blockType == ENRMRKD_BLOCK_LI && context->listItemDepth > 0) {
    context->listItemDepth--;
  }
  context->atLineStart = true;
  context->blockHasInline = true;

  if (blockType == ENRMRKD_BLOCK_UL || blockType == ENRMRKD_BLOCK_OL) {
    if (!context->listContainerStack.empty()) {
      context->listContainerStack.pop_back();
    }
    return 0;
  }

  // List items are tagged in onEnterBlock (not via isSupportedBlock); resolve
  // them here the same way as supported blocks.
  if (blockType == ENRMRKD_BLOCK_LI) {
    if (!context->openBlockStack.empty()) {
      context->resolvedBlocks.push_back(context->openBlockStack.back());
      context->openBlockStack.pop_back();
    }
    return 0;
  }

  ENRMInputBlockType mappedType;
  if (!isSupportedBlock(blockType, mappedType)) {
    return 0;
  }

  if (context->openBlockStack.empty()) {
    return 0;
  }

  context->resolvedBlocks.push_back(context->openBlockStack.back());
  context->openBlockStack.pop_back();
  return 0;
}

static int onEnterSpan(ENRMRKD_SPANTYPE spanType, void *detail, void *userdata)
{
  auto *context = static_cast<ParseContext *>(userdata);

  // Budops fork: block image detection. Spans inside an image's alt text do
  // not change where the image stands on its line.
  if (spanType == ENRMRKD_SPAN_IMG) {
    if (context->imageDepth == 0) {
      settlePendingImage(context, false);
      ImageSpanInfo image;
      ENRMRKD_BLOCKTYPE parent = context->md4cBlockStack.empty() ? ENRMRKD_BLOCK_DOC : context->md4cBlockStack.back();
      bool title = false;
      if (detail) {
        auto *imageDetail = static_cast<ENRMRKD_SPAN_IMG_DETAIL *>(detail);
        image.src = attributeText(imageDetail->src);
        title = imageDetail->title.size > 0;
        const char *src = imageDetail->src.text;
        if (src && src >= context->buffer && src < context->buffer + context->bufferLength) {
          image.srcByteOffset = src - context->buffer;
        }
      }
      // Under a list item only on a later line - a lazy continuation, which is
      // how an image line written after an item reads back - never on the
      // item's own first line.
      bool firstInListItem = context->listItemDepth > 0 && !context->blockHasInline;
      image.candidate = context->atLineStart && context->openStack.empty() && !title && !firstInListItem &&
                        (parent == ENRMRKD_BLOCK_P || parent == ENRMRKD_BLOCK_LI);
      context->images.push_back(image);
      context->openImage = context->images.size() - 1;
      context->atLineStart = false;
      context->blockHasInline = true;
    }
    context->imageDepth++;
    return 0;
  }
  if (context->imageDepth == 0) {
    settlePendingImage(context, false);
    context->atLineStart = false;
    context->blockHasInline = true;
  }

  ENRMInputStyleType styleType;
  if (!isSupportedSpan(spanType, styleType)) {
    return 0;
  }
  InlineSpanInfo spanInfo;
  spanInfo.type = styleType;
  spanInfo.openingDelimiterByteOffset = context->lastTextEnd;

  if (spanType == ENRMRKD_SPAN_A && detail) {
    auto *linkDetail = static_cast<ENRMRKD_SPAN_A_DETAIL *>(detail);
    if (linkDetail->href.text && linkDetail->href.size > 0) {
      spanInfo.linkURL = std::string(linkDetail->href.text, linkDetail->href.size);
    }
  }

  context->openStack.push_back(spanInfo);
  return 0;
}

static int onLeaveSpan(ENRMRKD_SPANTYPE spanType, void *, void *userdata)
{
  auto *context = static_cast<ParseContext *>(userdata);

  // Budops fork: an image that closes waits for what follows it.
  if (spanType == ENRMRKD_SPAN_IMG) {
    if (context->imageDepth > 0 && --context->imageDepth == 0) {
      context->pendingImage = context->openImage;
      context->openImage = SIZE_MAX;
    }
    return 0;
  }
  if (context->imageDepth == 0) {
    settlePendingImage(context, false);
    context->atLineStart = false;
  }

  ENRMInputStyleType styleType;
  if (!isSupportedSpan(spanType, styleType)) {
    return 0;
  }

  if (context->openStack.empty()) {
    return 0;
  }

  context->resolved.push_back(context->openStack.back());
  context->openStack.pop_back();
  return 0;
}

static int onText(ENRMRKD_TEXTTYPE textType, const ENRMRKD_CHAR *text, ENRMRKD_SIZE size, void *userdata)
{
  if (!text || size == 0) {
    return 0;
  }
  auto *context = static_cast<ParseContext *>(userdata);
  bool lineBreak = textType == ENRMRKD_TEXT_SOFTBR || textType == ENRMRKD_TEXT_BR;

  // Budops fork: block image detection, before the out-of-buffer early return
  // below (md4c reports line breaks with a pointer outside the buffer).
  if (context->imageDepth > 0 && context->openImage != SIZE_MAX) {
    ImageSpanInfo &image = context->images[context->openImage];
    if (lineBreak) {
      image.candidate = false; // an alt running over two lines
    } else {
      image.alt.append(text, size);
      if (image.altByteOffset == kByteOffsetUnset && text >= context->buffer &&
          text < context->buffer + context->bufferLength) {
        image.altByteOffset = text - context->buffer;
      }
    }
  } else if (context->imageDepth == 0) {
    settlePendingImage(context, lineBreak);
    context->atLineStart = lineBreak;
    context->blockHasInline = true;
  }

  // md4c passes pointers outside the input buffer for synthetic tokens
  // (e.g. ENRMRKD_TEXT_SOFTBR, ENRMRKD_TEXT_BR use a string literal "\n").
  // Pointer arithmetic against context->buffer would underflow, corrupting offsets.
  //
  // Skipping out-of-buffer tokens means lastTextEnd doesn't advance past
  // synthetic newlines. Inline-span offsets stay correct because spans never
  // straddle a synthetic break; block offsets are derived from real text below.
  bool insideBuffer = (text >= context->buffer && text < context->buffer + context->bufferLength);
  if (!insideBuffer) {
    return 0;
  }

  size_t textStart = text - context->buffer;
  size_t textEnd = textStart + size;
  context->textStartOffsets.push_back(textStart);

  if (textStart > 0 && context->buffer[textStart - 1] == '\\' && (textStart - 1) >= context->lastTextEnd) {
    context->escapeByteOffsets.push_back(textStart - 1);
  }

  for (auto &openSpan : context->openStack) {
    if (openSpan.contentStartByteOffset == kByteOffsetUnset) {
      openSpan.contentStartByteOffset = textStart;
    }
    openSpan.contentEndByteOffset = textEnd;
  }
  for (auto &openBlock : context->openBlockStack) {
    if (openBlock.contentStartByteOffset == kByteOffsetUnset) {
      openBlock.contentStartByteOffset = textStart;
    }
    openBlock.contentEndByteOffset = textEnd;
  }
  context->lastTextEnd = textEnd;
  return 0;
}

static bool runMd4cParse(NSString *markdown, ParseContext &context)
{
  NSString *completed = ENRMInputRemendComplete(markdown);
  const char *completedUTF8 = [completed UTF8String];
  size_t completedLength = strlen(completedUTF8);
  size_t originalLength = [markdown lengthOfBytesUsingEncoding:NSUTF8StringEncoding];

  context.buffer = completedUTF8;
  context.bufferLength = completedLength;
  context.originalLength = originalLength;

  ENRMRKD_PARSER parser = {
      .abi_version = 0,
      .flags = ENRMRKD_FLAG_NOHTML | ENRMRKD_FLAG_UNDERLINE | ENRMRKD_FLAG_STRIKETHROUGH | ENRMRKD_FLAG_SPOILERS,
      .enter_block = onEnterBlock,
      .leave_block = onLeaveBlock,
      .enter_span = onEnterSpan,
      .leave_span = onLeaveSpan,
      .text = onText,
      .debug_log = nullptr,
      .syntax = nullptr,
  };

  return enrmrkd_parse(completedUTF8, (ENRMRKD_SIZE)completedLength, &parser, &context) == 0;
}

// Builds inline styled ranges (raw-markdown UTF-16 coords) from a completed
// parse. Split out so parseToPlainTextAndRanges: can derive inline and block
// ranges from ONE md4c run instead of parsing twice.
static NSArray<ENRMInputStyledRange *> *styledRangesFromContext(const ParseContext &context,
                                                                const std::vector<NSUInteger> &byteMap)
{
  NSMutableArray<ENRMInputStyledRange *> *results = [NSMutableArray arrayWithCapacity:context.resolved.size()];

  for (const auto &spanInfo : context.resolved) {
    if (spanInfo.contentStartByteOffset == kByteOffsetUnset || spanInfo.contentEndByteOffset == kByteOffsetUnset ||
        spanInfo.contentStartByteOffset > context.originalLength) {
      continue;
    }

    ENRMInputStyledRange *styledRange = [[ENRMInputStyledRange alloc] init];
    styledRange.type = spanInfo.type;

    if (spanInfo.type == ENRMInputStyleTypeLink && !spanInfo.linkURL.empty()) {
      styledRange.url = [NSString stringWithUTF8String:spanInfo.linkURL.c_str()];
    }

    NSUInteger contentStart = mapByteOffset(byteMap, spanInfo.contentStartByteOffset, context.bufferLength);
    NSUInteger contentEnd = mapByteOffset(byteMap, spanInfo.contentEndByteOffset, context.bufferLength);
    styledRange.contentRange = NSMakeRange(contentStart, contentEnd - contentStart);

    NSUInteger openStart = mapByteOffset(byteMap, spanInfo.openingDelimiterByteOffset, context.bufferLength);
    NSRange openingRange = NSMakeRange(openStart, contentStart - openStart);

    size_t closingEndByte = std::min(closingDelimiterEndByte(context, spanInfo), context.bufferLength);
    NSUInteger closingStart = mapByteOffset(byteMap, spanInfo.contentEndByteOffset, context.bufferLength);
    NSUInteger closingEnd = mapByteOffset(byteMap, closingEndByte, context.bufferLength);
    NSRange closingRange = NSMakeRange(closingStart, closingEnd - closingStart);

    styledRange.syntaxRanges = @[ [NSValue valueWithRange:openingRange], [NSValue valueWithRange:closingRange] ];

    NSUInteger fullStart = openingRange.location;
    NSUInteger fullEnd = NSMaxRange(closingRange);
    styledRange.fullRange = NSMakeRange(fullStart, fullEnd - fullStart);

    styledRange.isComplete = (closingEndByte <= context.originalLength);

    [results addObject:styledRange];
  }

  [results sortUsingComparator:^NSComparisonResult(ENRMInputStyledRange *first, ENRMInputStyledRange *second) {
    NSUInteger a = first.fullRange.location, b = second.fullRange.location;
    return (a < b) ? NSOrderedAscending : (a > b) ? NSOrderedDescending : NSOrderedSame;
  }];

  return results;
}

// Builds block-level ranges (raw-markdown UTF-16 coords) from the same
// completed parse, mirroring styledRangesFromContext for inline spans.
// Paragraph blocks (the implicit default) are omitted — only blocks a handler
// claims are returned.
static NSArray<ENRMBlockRange *> *blockRangesFromContext(const ParseContext &context,
                                                         const std::vector<NSUInteger> &byteMap, NSString *markdown)
{
  NSMutableArray<ENRMBlockRange *> *results = [NSMutableArray arrayWithCapacity:context.resolvedBlocks.size()];

  for (const auto &blockInfo : context.resolvedBlocks) {
    if (blockInfo.type == ENRMInputBlockTypeParagraph) {
      continue;
    }
    if (blockInfo.contentStartByteOffset == kByteOffsetUnset || blockInfo.contentEndByteOffset == kByteOffsetUnset ||
        blockInfo.contentStartByteOffset > context.originalLength) {
      continue;
    }

    NSUInteger contentStart = mapByteOffset(byteMap, blockInfo.contentStartByteOffset, context.bufferLength);
    NSUInteger contentEnd = mapByteOffset(byteMap, blockInfo.contentEndByteOffset, context.bufferLength);
    if (contentEnd <= contentStart) {
      continue;
    }

    // A list item accumulates all text in its subtree, so a parent item's range
    // runs through its nested sublist. Clip each item to its own first line so
    // nested items keep their own (deeper) depth rather than being overwritten
    // by the parent's range. Input list items are single-line.
    if (ENRMBlockTypeIsListItem(blockInfo.type) && contentEnd <= markdown.length) {
      NSRange newline = [markdown rangeOfString:@"\n"
                                        options:0
                                          range:NSMakeRange(contentStart, contentEnd - contentStart)];
      if (newline.location != NSNotFound) {
        contentEnd = newline.location;
      }
      if (contentEnd <= contentStart) {
        continue;
      }
    }

    [results addObject:[ENRMBlockRange rangeWithType:blockInfo.type
                                               range:NSMakeRange(contentStart, contentEnd - contentStart)
                                               level:blockInfo.level]];
  }

  return results;
}

static NSString *stringFromUTF8(const std::string &value)
{
  return [[NSString alloc] initWithBytes:value.data() length:value.size() encoding:NSUTF8StringEncoding];
}

static BOOL isLineSpace(unichar character)
{
  return character == ' ' || character == '\t';
}

// Budops fork: the block images of a completed parse, each with its raw line
// (spaces and tabs trimmed from both ends). The line must start with "![" and
// end with ")": a reference image ("![a][r]") is left as it was in 1.2.0.
static NSArray<ENRMRawBlockImage *> *blockImagesFromContext(const ParseContext &context,
                                                            const std::vector<NSUInteger> &byteMap, NSString *markdown)
{
  NSMutableArray<ENRMRawBlockImage *> *results = [NSMutableArray array];
  NSUInteger rawLength = markdown.length;
  NSInteger previousLineEnd = -1;
  for (const auto &image : context.images) {
    size_t anchorByte = image.altByteOffset != kByteOffsetUnset ? image.altByteOffset : image.srcByteOffset;
    if (!image.confirmed || anchorByte == kByteOffsetUnset || anchorByte >= context.originalLength) {
      continue;
    }
    NSUInteger anchor = mapByteOffset(byteMap, anchorByte, context.bufferLength);
    if (anchor >= rawLength) {
      continue;
    }
    NSUInteger lineStart = anchor;
    while (lineStart > 0 && [markdown characterAtIndex:lineStart - 1] != '\n') {
      lineStart--;
    }
    NSUInteger rawLineEnd = anchor;
    while (rawLineEnd < rawLength && [markdown characterAtIndex:rawLineEnd] != '\n') {
      rawLineEnd++;
    }
    while (rawLineEnd > lineStart && [markdown characterAtIndex:rawLineEnd - 1] == '\r') {
      rawLineEnd--;
    }
    NSUInteger lineEnd = rawLineEnd;
    while (lineEnd > lineStart && isLineSpace([markdown characterAtIndex:lineEnd - 1])) {
      lineEnd--;
    }
    NSUInteger contentStart = lineStart;
    while (contentStart < lineEnd && isLineSpace([markdown characterAtIndex:contentStart])) {
      contentStart++;
    }
    if (lineEnd < contentStart + 5 || (NSInteger)lineStart <= previousLineEnd ||
        [markdown characterAtIndex:contentStart] != '!' || [markdown characterAtIndex:contentStart + 1] != '[' ||
        [markdown characterAtIndex:lineEnd - 1] != ')') {
      continue;
    }
    NSString *url = stringFromUTF8(image.src);
    if (url == nil) {
      continue;
    }
    ENRMRawBlockImage *result = [[ENRMRawBlockImage alloc] init];
    // The whole raw line, spaces at both ends included: they go with the syntax.
    result.lineRange = NSMakeRange(lineStart, rawLineEnd - lineStart);
    result.survivor = lineEnd - 1;
    result.url = url;
    result.alt = stringFromUTF8(image.alt) ?: @"";
    [results addObject:result];
    previousLineEnd = (NSInteger)rawLineEnd;
  }
  return results;
}

} // namespace

@implementation ENRMInputParser

- (NSArray<ENRMInputStyledRange *> *)parse:(NSString *)markdown
{
  if (markdown.length == 0) {
    return @[];
  }

  ParseContext context;
  if (!runMd4cParse(markdown, context)) {
    return @[];
  }

  auto byteMap = buildByteToUTF16Map(context.buffer, context.bufferLength);
  return styledRangesFromContext(context, byteMap);
}

- (ENRMParseResult *)parseToPlainTextAndRanges:(NSString *)source
{
  ENRMParseResult *parseResult = [[ENRMParseResult alloc] init];

  // Budops fork: a U+FFFC in the input is only ever a block image's, made by
  // this parser; one coming in with the Markdown is dropped.
  NSString *markdown = [source stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""];

  if (markdown.length == 0) {
    parseResult.plainText = @"";
    parseResult.formattingRanges = @[];
    parseResult.blockRanges = @[];
    return parseResult;
  }

  // One md4c run feeds both pipelines: inline styled ranges and block ranges
  // are derived from the same ParseContext.
  ParseContext context;
  NSArray<ENRMInputStyledRange *> *styledRanges = @[];
  NSArray<ENRMBlockRange *> *rawBlockRanges = @[];
  NSMutableIndexSet *escapeIndexes = [NSMutableIndexSet indexSet];
  NSArray<ENRMRawBlockImage *> *rawImages = @[];
  if (runMd4cParse(markdown, context)) {
    auto byteMap = buildByteToUTF16Map(context.buffer, context.bufferLength);
    styledRanges = styledRangesFromContext(context, byteMap);
    rawBlockRanges = blockRangesFromContext(context, byteMap, markdown);
    rawImages = blockImagesFromContext(context, byteMap, markdown);
    for (size_t escapeByte : context.escapeByteOffsets) {
      NSUInteger escapeIndex = mapByteOffset(byteMap, escapeByte, context.bufferLength);
      if (escapeIndex < markdown.length) {
        [escapeIndexes addIndex:escapeIndex];
      }
    }
  }

  NSUInteger rawLength = markdown.length;

  NSMutableIndexSet *syntaxIndexes = [NSMutableIndexSet indexSet];
  for (ENRMInputStyledRange *styledRange in styledRanges) {
    if (!styledRange.isComplete)
      continue;
    for (NSValue *syntaxValue in styledRange.syntaxRanges) {
      NSRange syntaxRange = [syntaxValue rangeValue];
      if (NSMaxRange(syntaxRange) > rawLength) {
        syntaxRange.length = (syntaxRange.location < rawLength) ? rawLength - syntaxRange.location : 0;
      }
      if (syntaxRange.length > 0) {
        [syntaxIndexes addIndexesInRange:syntaxRange];
      }
    }
  }

  // Strip block markers (e.g. "# ") from plain text — same as inline delimiters.
  // Without this the marker survives and the serializer doubles it ("# # ").
  for (ENRMBlockRange *rawBlock in rawBlockRanges) {
    NSUInteger contentStart = rawBlock.range.location;
    if (contentStart == 0 || contentStart > rawLength) {
      continue;
    }
    NSUInteger lineStart = contentStart;
    while (lineStart > 0) {
      unichar previous = [markdown characterAtIndex:lineStart - 1];
      if (previous == '\n' || previous == '\r') {
        break;
      }
      lineStart--;
    }
    if (contentStart > lineStart) {
      [syntaxIndexes addIndexesInRange:NSMakeRange(lineStart, contentStart - lineStart)];
    }
  }

  [syntaxIndexes addIndexes:escapeIndexes];

  // Strip \n/\r from syntax ranges — newlines are structural content, not
  // markdown syntax, and must survive into the plain text.
  NSMutableIndexSet *newlineIndexes = [NSMutableIndexSet indexSet];
  [syntaxIndexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
    if (index < rawLength) {
      unichar character = [markdown characterAtIndex:index];
      if (character == '\n' || character == '\r') {
        [newlineIndexes addIndex:index];
      }
    }
  }];
  [syntaxIndexes removeIndexes:newlineIndexes];

  // Budops fork: a block image's line collapses to the one character that
  // stands for it - its closing ")", which becomes U+FFFC below - so the raw to
  // plain mapping keeps its one-to-one bookkeeping.
  for (ENRMRawBlockImage *image in rawImages) {
    [syntaxIndexes addIndexesInRange:image.lineRange];
  }
  for (ENRMRawBlockImage *image in rawImages) {
    [syntaxIndexes removeIndex:image.survivor];
  }

  NSMutableString *plainText = [NSMutableString stringWithCapacity:rawLength];
  __block std::vector<NSUInteger> rawToPlainMap(rawLength + 1, 0);

  __block NSUInteger plainPosition = 0;
  __block NSUInteger previousEnd = 0;

  [syntaxIndexes enumerateRangesUsingBlock:^(NSRange syntaxRange, BOOL *stop) {
    if (syntaxRange.location > previousEnd) {
      NSRange visibleRange = NSMakeRange(previousEnd, syntaxRange.location - previousEnd);
      [plainText appendString:[markdown substringWithRange:visibleRange]];
      for (NSUInteger rawIndex = previousEnd; rawIndex < syntaxRange.location; rawIndex++) {
        rawToPlainMap[rawIndex] = plainPosition++;
      }
    }
    for (NSUInteger rawIndex = syntaxRange.location; rawIndex < NSMaxRange(syntaxRange); rawIndex++) {
      rawToPlainMap[rawIndex] = plainPosition;
    }
    previousEnd = NSMaxRange(syntaxRange);
  }];

  if (previousEnd < rawLength) {
    [plainText appendString:[markdown substringFromIndex:previousEnd]];
    for (NSUInteger rawIndex = previousEnd; rawIndex < rawLength; rawIndex++) {
      rawToPlainMap[rawIndex] = plainPosition++;
    }
  }
  rawToPlainMap[rawLength] = plainPosition;

  NSMutableArray<ENRMFormattingRange *> *formattingRanges = [NSMutableArray arrayWithCapacity:styledRanges.count];

  for (ENRMInputStyledRange *styledRange in styledRanges) {
    if (!styledRange.isComplete)
      continue;

    NSUInteger contentStart = styledRange.contentRange.location;
    NSUInteger contentEnd = NSMaxRange(styledRange.contentRange);

    if (contentStart > rawLength || contentEnd > rawLength)
      continue;

    NSUInteger plainStart = rawToPlainMap[contentStart];
    NSUInteger plainEnd = rawToPlainMap[contentEnd];

    if (plainEnd <= plainStart)
      continue;

    ENRMFormattingRange *formattingRange =
        [ENRMFormattingRange rangeWithType:styledRange.type
                                     range:NSMakeRange(plainStart, plainEnd - plainStart)
                                       url:styledRange.url];
    [formattingRanges addObject:formattingRange];
  }

  // Map block content ranges (raw-markdown coords) onto plain-text coords. The
  // block's marker syntax was stripped above, so the content range maps cleanly
  // onto the post-strip text and the block no longer covers the marker.
  NSMutableArray<ENRMBlockRange *> *blockRanges = [NSMutableArray arrayWithCapacity:rawBlockRanges.count];
  for (ENRMBlockRange *rawBlock in rawBlockRanges) {
    NSUInteger contentStart = rawBlock.range.location;
    NSUInteger contentEnd = NSMaxRange(rawBlock.range);
    if (contentStart > rawLength || contentEnd > rawLength)
      continue;

    NSUInteger plainStart = rawToPlainMap[contentStart];
    NSUInteger plainEnd = rawToPlainMap[contentEnd];
    if (plainEnd <= plainStart)
      continue;

    [blockRanges addObject:[ENRMBlockRange rangeWithType:rawBlock.type
                                                   range:NSMakeRange(plainStart, plainEnd - plainStart)
                                                   level:rawBlock.level]];
  }

  // Budops fork: the character left of each image line stands for the image.
  for (ENRMRawBlockImage *image in rawImages) {
    NSUInteger plainIndex = rawToPlainMap[image.survivor];
    if (plainIndex >= plainText.length) {
      continue;
    }
    [plainText replaceCharactersInRange:NSMakeRange(plainIndex, 1) withString:@"\uFFFC"];
    [blockRanges addObject:[ENRMBlockRange imageRangeAtLocation:plainIndex url:image.url alt:image.alt]];
  }

  parseResult.plainText = plainText;
  parseResult.formattingRanges = formattingRanges;
  parseResult.blockRanges = blockRanges;
  return parseResult;
}

@end
