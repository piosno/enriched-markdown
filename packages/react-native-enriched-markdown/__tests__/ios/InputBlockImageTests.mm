// Budops fork: block images in the iOS input - parsing a line holding only
// `![alt](url)` into one U+FFFC with an image block, writing it back, the block
// store keeping the image on its line, and the edit rules around images (the
// same cases as __tests__/web-input-image-block.test.ts and
// __tests__/web-input-image-editing.test.ts).
#import "../../ios/input/ENRMBlockRange.h"
#import "../../ios/input/ENRMBlockStore.h"
#import "../../ios/input/ENRMFormattingRange.h"
#import "../../ios/input/ENRMImageEdits.h"
#import "../../ios/input/ENRMInputParser.h"
#import "../../ios/input/ENRMMarkdownSerializer.h"
#import <XCTest/XCTest.h>

static NSString *const kENRMTestImage = @"￼";

static NSString *ENRMBlockImageTestSerialize(ENRMParseResult *parsed)
{
  return [ENRMMarkdownSerializer serializePlainText:parsed.plainText
      ranges:parsed.formattingRanges
      blockRanges:parsed.blockRanges
      blockPrefixProvider:^NSString *(ENRMBlockRange *block) {
        if (block.type == ENRMInputBlockTypeUnorderedListItem) {
          return @"- ";
        }
        if (block.type == ENRMInputBlockTypeOrderedListItem) {
          return [NSString stringWithFormat:@"%ld. ", (long)block.ordinal];
        }
        NSInteger level = ENRMHeadingLevelForBlockType(block.type);
        return level > 0 ? [[@"" stringByPaddingToLength:level withString:@"#"
                                         startingAtIndex:0] stringByAppendingString:@" "]
                         : @"";
      }
      blockLineProvider:^NSString *(ENRMBlockRange *block) {
        return block.isImage ? ENRMImageMarkdown(block.imageURL, block.imageAlt) : nil;
      }];
}

static NSArray<ENRMBlockRange *> *ENRMBlockImageTestImages(ENRMParseResult *parsed)
{
  return [parsed.blockRanges
      filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(ENRMBlockRange *block, NSDictionary *bindings) {
        return block.type == ENRMInputBlockTypeImage;
      }]];
}

/// Positions of `text` holding a U+FFFC count as images.
static ENRMIsImageAt ENRMBlockImageTestTester(NSString *text)
{
  return ^BOOL(NSUInteger position) { return position < text.length && [text characterAtIndex:position] == 0xFFFC; };
}

static NSString *ENRMBlockImageTestApply(NSString *text, ENRMImageAdjustedEdit *edit)
{
  return [text stringByReplacingCharactersInRange:edit.range withString:edit.text];
}

@interface ENRMInputBlockImageTests : XCTestCase
@end

@implementation ENRMInputBlockImageTests

#pragma mark - Parsing

- (void)testImageAloneBecomesOneCharacterAndABlock
{
  ENRMParseResult *parsed = [[ENRMInputParser alloc] parseToPlainTextAndRanges:@"![Zdjęcie](budops-photo:a1)"];
  XCTAssertEqualObjects(parsed.plainText, kENRMTestImage);
  XCTAssertEqual(parsed.blockRanges.count, 1u);
  ENRMBlockRange *image = parsed.blockRanges.firstObject;
  XCTAssertEqual(image.type, ENRMInputBlockTypeImage);
  XCTAssertTrue(NSEqualRanges(image.range, NSMakeRange(0, 1)));
  XCTAssertEqualObjects(image.imageURL, @"budops-photo:a1");
  XCTAssertEqualObjects(image.imageAlt, @"Zdjęcie");
  XCTAssertEqual(parsed.formattingRanges.count, 0u);
}

- (void)testImageOnItsOwnLineBetweenLinesOfOneParagraph
{
  ENRMParseResult *parsed =
      [[ENRMInputParser alloc] parseToPlainTextAndRanges:@"Przed betonowaniem:\n![Zbrojenie](budops-photo:a1)\nPo:"];
  XCTAssertEqualObjects(parsed.plainText,
                        ([NSString stringWithFormat:@"Przed betonowaniem:\n%@\nPo:", kENRMTestImage]));
  NSArray<ENRMBlockRange *> *images = ENRMBlockImageTestImages(parsed);
  XCTAssertEqual(images.count, 1u);
  XCTAssertEqual(images.firstObject.range.location, 20u);
  XCTAssertEqualObjects(images.firstObject.imageAlt, @"Zbrojenie");
}

- (void)testImagesInARowAndBlankLines
{
  ENRMParseResult *parsed = [[ENRMInputParser alloc]
      parseToPlainTextAndRanges:@"![A](budops-photo:a)\n![B](budops-photo:b)\n\ntekst\n\n![C](budops-photo:c)"];
  XCTAssertEqualObjects(parsed.plainText, ([NSString stringWithFormat:@"%1$@\n%1$@\n\ntekst\n\n%1$@", kENRMTestImage]));
  NSArray<ENRMBlockRange *> *images = ENRMBlockImageTestImages(parsed);
  XCTAssertEqual(images.count, 3u);
  XCTAssertEqual(images[0].range.location, 0u);
  XCTAssertEqual(images[1].range.location, 2u);
  XCTAssertEqual(images[2].range.location, 12u);
  XCTAssertEqualObjects(images[2].imageAlt, @"C");
}

- (void)testImageInsideTextListItemHeadingStyleOrWithTitleStaysAsBefore
{
  for (NSString *markdown in @[
         @"Zobacz ![A](budops-photo:a) tutaj", @"- ![A](budops-photo:a)", @"# ![A](budops-photo:a)",
         @"**![A](budops-photo:a)**", @"![A](budops-photo:a \"tytuł\")", @"![A](u) ![B](v)", @"> ![A](u)",
         @"![A][r]\n\n[r]: http://x", @"```\n![A](u)\n```"
       ]) {
    ENRMParseResult *parsed = [[ENRMInputParser alloc] parseToPlainTextAndRanges:markdown];
    XCTAssertFalse([parsed.plainText containsString:kENRMTestImage], @"%@", markdown);
    XCTAssertEqual(ENRMBlockImageTestImages(parsed).count, 0u, @"%@", markdown);
  }
}

- (void)testEmptyCaptionAndSpacesAroundTheLine
{
  ENRMParseResult *parsed = [[ENRMInputParser alloc] parseToPlainTextAndRanges:@"![](budops-photo:a)"];
  XCTAssertEqualObjects(parsed.blockRanges.firstObject.imageAlt, @"");
  parsed = [[ENRMInputParser alloc] parseToPlainTextAndRanges:@"  ![A](u)  \nb"];
  XCTAssertEqualObjects(parsed.plainText, ([NSString stringWithFormat:@"%@\nb", kENRMTestImage]));
}

- (void)testARawObjectReplacementCharacterIsDropped
{
  ENRMParseResult *parsed = [[ENRMInputParser alloc] parseToPlainTextAndRanges:@"a￼b"];
  XCTAssertEqualObjects(parsed.plainText, @"ab");
}

#pragma mark - Serializing

- (void)testRoundTrip
{
  for (NSString *markdown in @[
         @"![Zdjęcie](budops-photo:a1)", @"Przed betonowaniem:\n![Zbrojenie przed wylaniem](budops-photo:a1)\nPo:",
         @"![A](budops-photo:a)\n![B](budops-photo:b)\n\ntekst\n\n![C](budops-photo:c)",
         @"## Stan zero\n\n![](budops-photo:a)\n\n- punkt", @"- punkt\n![A](budops-photo:a)\ntekst",
         @"1. punkt\n![A](budops-photo:a)", @"**a**\n![x](u)\n**b**", @"![a b](<file:///a b(1).jpg>)"
       ]) {
    ENRMParseResult *parsed = [[ENRMInputParser alloc] parseToPlainTextAndRanges:markdown];
    XCTAssertEqualObjects(ENRMBlockImageTestSerialize(parsed), markdown);
  }
}

- (void)testImageMarkdownKeepsOneLineNoBracketsAndAnEncodedURL
{
  XCTAssertEqualObjects(ENRMImageMarkdown(@"file:///a b(1).jpg", @"a [b]\nc"), @"![a  b  c](<file:///a b(1).jpg>)");
}

- (void)testNoStyleDelimitersAroundAnImage
{
  NSString *text = [NSString stringWithFormat:@"a\n%@\nb", kENRMTestImage];
  NSString *markdown = [ENRMMarkdownSerializer serializePlainText:text
      ranges:@[ [ENRMFormattingRange rangeWithType:ENRMInputStyleTypeStrong range:NSMakeRange(0, 5)] ]
      blockRanges:@[ [ENRMBlockRange imageRangeAtLocation:2 url:@"u" alt:@"x"] ]
      blockPrefixProvider:^NSString *(ENRMBlockRange *block) { return @""; }
      blockLineProvider:^NSString *(ENRMBlockRange *block) {
        return ENRMImageMarkdown(block.imageURL, block.imageAlt);
      }];
  XCTAssertEqualObjects(markdown, @"**a**\n![x](u)\n**b**");
}

- (void)testACharacterNoImageClaimsIsDropped
{
  NSString *markdown = [ENRMMarkdownSerializer serializePlainText:[NSString stringWithFormat:@"a%@b", kENRMTestImage]
                                                           ranges:@[]
                                                      blockRanges:@[]
                                              blockPrefixProvider:nil
                                                blockLineProvider:nil];
  XCTAssertEqualObjects(markdown, @"ab");
}

#pragma mark - Block store

- (void)testTextTypedInFrontOfAnImageNeverJoinsIt
{
  ENRMBlockStore *store = [[ENRMBlockStore alloc] init];
  [store setRanges:@[ [ENRMBlockRange imageRangeAtLocation:2 url:@"u" alt:@"x"] ]];
  [store adjustForEditAtLocation:2 deletedLength:0 insertedLength:2];
  [store normalizeToLineBoundsInText:[NSString stringWithFormat:@"a\nz\n%@\nb", kENRMTestImage]];
  XCTAssertEqual(store.allRanges.count, 1u);
  XCTAssertEqual(store.allRanges.firstObject.range.location, 4u);
  XCTAssertEqualObjects(store.allRanges.firstObject.imageURL, @"u");
}

- (void)testAnImageOnALineWithTextIsDropped
{
  ENRMBlockStore *store = [[ENRMBlockStore alloc] init];
  [store setRanges:@[ [ENRMBlockRange imageRangeAtLocation:0 url:@"u" alt:@"x"] ]];
  [store adjustForEditAtLocation:1 deletedLength:0 insertedLength:1];
  [store normalizeToLineBoundsInText:[NSString stringWithFormat:@"%@q", kENRMTestImage]];
  XCTAssertEqual(store.allRanges.count, 0u);
}

- (void)testHeadingAndListTogglesPassOverAnImage
{
  NSString *text = [NSString stringWithFormat:@"a\n%@\nb", kENRMTestImage];
  ENRMBlockStore *store = [[ENRMBlockStore alloc] init];
  [store setRanges:@[ [ENRMBlockRange imageRangeAtLocation:2 url:@"u" alt:@"x"] ]];
  [store setBlockType:ENRMInputBlockTypeUnorderedListItem level:0 forParagraphRange:NSMakeRange(2, 0) inText:text];
  [store removeBlockInParagraphRange:NSMakeRange(0, text.length) inText:text];
  XCTAssertEqual(store.allRanges.count, 1u);
  XCTAssertTrue(store.allRanges.firstObject.isImage);
}

- (void)testAnImagePrototypeNeedsALineOfItsOwn
{
  NSString *text = [NSString stringWithFormat:@"a%@", kENRMTestImage];
  ENRMBlockStore *store = [[ENRMBlockStore alloc] init];
  [store setBlockFromPrototype:[ENRMBlockRange imageRangeAtLocation:1 url:@"u" alt:@""]
             forParagraphRange:NSMakeRange(1, 0)
                        inText:text];
  XCTAssertEqual(store.allRanges.count, 0u);
}

#pragma mark - Edit rules

- (void)testBackspaceSelectsTheImageFirst
{
  NSString *text = [NSString stringWithFormat:@"a\n%@\nb", kENRMTestImage];
  ENRMImageKeyAction afterImage = ENRMBackspaceAtImage(text, 3, ENRMBlockImageTestTester(text));
  XCTAssertEqual(afterImage.kind, ENRMImageKeyActionSelect);
  XCTAssertEqual(afterImage.start, 2u);
  ENRMImageKeyAction lineUnder = ENRMBackspaceAtImage(text, 4, ENRMBlockImageTestTester(text));
  XCTAssertEqual(lineUnder.kind, ENRMImageKeyActionSelect);
  XCTAssertEqual(lineUnder.start, 2u);
}

- (void)testDeletingASelectedImageTakesItsLine
{
  NSString *text = [NSString stringWithFormat:@"a\n%@\nb", kENRMTestImage];
  ENRMImageAdjustedEdit *edit =
      ENRMAdjustEditAroundImages(text, NSMakeRange(2, 1), @"", ENRMBlockImageTestTester(text));
  XCTAssertEqualObjects(ENRMBlockImageTestApply(text, edit), @"a\nb");
  NSString *last = [NSString stringWithFormat:@"a\n%@", kENRMTestImage];
  edit = ENRMAdjustEditAroundImages(last, NSMakeRange(2, 1), @"", ENRMBlockImageTestTester(last));
  XCTAssertEqualObjects(ENRMBlockImageTestApply(last, edit), @"a");
}

- (void)testBackspaceInFrontOfAnImageStepsUpOrDropsAnEmptyLine
{
  NSString *text = [NSString stringWithFormat:@"a\n%@", kENRMTestImage];
  ENRMImageKeyAction step = ENRMBackspaceAtImage(text, 2, ENRMBlockImageTestTester(text));
  XCTAssertEqual(step.kind, ENRMImageKeyActionMove);
  XCTAssertEqual(step.start, 1u);
  NSString *empty = [NSString stringWithFormat:@"a\n\n%@", kENRMTestImage];
  ENRMImageKeyAction drop = ENRMBackspaceAtImage(empty, 3, ENRMBlockImageTestTester(empty));
  XCTAssertEqual(drop.kind, ENRMImageKeyActionDelete);
  XCTAssertEqual(drop.start, 2u);
  XCTAssertEqual(drop.end, 3u);
}

- (void)testDeleteSelectsFromInFrontOrTheLineAbove
{
  NSString *text = [NSString stringWithFormat:@"a\n%@\nb", kENRMTestImage];
  ENRMImageKeyAction lineAbove = ENRMDeleteForwardAtImage(text, 1, ENRMBlockImageTestTester(text));
  XCTAssertEqual(lineAbove.kind, ENRMImageKeyActionSelect);
  XCTAssertEqual(lineAbove.start, 2u);
  ENRMImageKeyAction inFront = ENRMDeleteForwardAtImage(text, 2, ENRMBlockImageTestTester(text));
  XCTAssertEqual(inFront.kind, ENRMImageKeyActionSelect);
}

- (void)testTextTypedNextToAnImageGoesToALineOfItsOwn
{
  NSString *text = [NSString stringWithFormat:@"a\n%@\nb", kENRMTestImage];
  ENRMImageAdjustedEdit *after =
      ENRMAdjustEditAroundImages(text, NSMakeRange(3, 0), @"z", ENRMBlockImageTestTester(text));
  XCTAssertEqualObjects(ENRMBlockImageTestApply(text, after),
                        ([NSString stringWithFormat:@"a\n%@\nz\nb", kENRMTestImage]));
  ENRMImageAdjustedEdit *before =
      ENRMAdjustEditAroundImages(text, NSMakeRange(2, 0), @"z", ENRMBlockImageTestTester(text));
  XCTAssertEqualObjects(ENRMBlockImageTestApply(text, before),
                        ([NSString stringWithFormat:@"a\nz\n%@\nb", kENRMTestImage]));
  XCTAssertEqual(before.caret, 3u);
}

- (void)testEnterInFrontOfAnImageOpensALineAbove
{
  NSString *text = kENRMTestImage;
  ENRMImageAdjustedEdit *edit =
      ENRMAdjustEditAroundImages(text, NSMakeRange(0, 0), @"\n", ENRMBlockImageTestTester(text));
  XCTAssertEqualObjects(ENRMBlockImageTestApply(text, edit), ([NSString stringWithFormat:@"\n%@", kENRMTestImage]));
  XCTAssertEqual(edit.caret, 0u);
  ENRMImageAdjustedEdit *below =
      ENRMAdjustEditAroundImages(text, NSMakeRange(1, 0), @"\n", ENRMBlockImageTestTester(text));
  XCTAssertFalse(below.changed);
}

- (void)testInsertImageSplitsTheLineAndPutsTheCaretUnderIt
{
  ENRMImageInsertion middle = ENRMImageInsertionForRange(@"abcd", NSMakeRange(2, 0));
  XCTAssertEqualObjects(ENRMImageInsertionText(middle), ([NSString stringWithFormat:@"\n%@\n", kENRMTestImage]));
  XCTAssertEqual(middle.imageOffset, 1u);
  XCTAssertEqual(middle.caretOffset, 3u);
  ENRMImageInsertion end = ENRMImageInsertionForRange(@"abc", NSMakeRange(3, 0));
  XCTAssertEqualObjects(ENRMImageInsertionText(end), ([NSString stringWithFormat:@"\n%@\n", kENRMTestImage]));
  ENRMImageInsertion lineEnd = ENRMImageInsertionForRange(@"ab\ncd", NSMakeRange(2, 0));
  XCTAssertEqualObjects(ENRMImageInsertionText(lineEnd), ([NSString stringWithFormat:@"\n%@", kENRMTestImage]));
  XCTAssertEqual(lineEnd.caretOffset, 3u);
}

@end
