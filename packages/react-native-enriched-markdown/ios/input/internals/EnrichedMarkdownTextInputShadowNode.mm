#import "EnrichedMarkdownTextInputShadowNode.h"
#import "ENRMEditSession.h"
#import "EnrichedMarkdownTextInput.h"
#import <react/utils/ManagedObjectWrapper.h>
#import <yoga/Yoga.h>
#include <algorithm>
#include <cmath>

// BUDOPS patch (055): the result of a measurement on the main thread, shared with the layout thread that may stop waiting.
@interface ENRMPatchMeasureBox : NSObject
@property (nonatomic) CGSize size;
@property (nonatomic) BOOL measured;
@property (nonatomic) BOOL abandoned;
@end

@implementation ENRMPatchMeasureBox
@end

@interface EnrichedMarkdownTextInput (ENRMPatchMeasure)
- (void)requestHeightUpdate;
@end

namespace facebook::react {

extern const char EnrichedMarkdownTextInputComponentName[] = "EnrichedMarkdownTextInput";

EnrichedMarkdownTextInputShadowNode::EnrichedMarkdownTextInputShadowNode(const ShadowNodeFragment &fragment,
                                                                         const ShadowNodeFamily::Shared &family,
                                                                         ShadowNodeTraits traits)
    : ConcreteViewShadowNode(fragment, family, traits)
{
}

EnrichedMarkdownTextInputShadowNode::EnrichedMarkdownTextInputShadowNode(const ShadowNode &sourceShadowNode,
                                                                         const ShadowNodeFragment &fragment)
    : ConcreteViewShadowNode(sourceShadowNode, fragment),
      // BUDOPS patch (as react-native-enriched-html #852): a clone carries the counter the node already reacted to,
      // so only a new height request dirties the layout (otherwise every clone re-measures).
      localHeightRecalculationCounter_(
          static_cast<const EnrichedMarkdownTextInputShadowNode &>(sourceShadowNode).localHeightRecalculationCounter_)
{
  dirtyLayoutIfNeeded();
}

void EnrichedMarkdownTextInputShadowNode::dirtyLayoutIfNeeded()
{
  const auto state = this->getStateData();
  const int receivedCounter = state.getHeightRecalculationCounter();

  if (receivedCounter > localHeightRecalculationCounter_) {
    localHeightRecalculationCounter_ = receivedCounter;
    YGNodeMarkDirty(&yogaNode_);
  }
}

id EnrichedMarkdownTextInputShadowNode::setupMockInputView_(CGFloat width) const
{
  EnrichedMarkdownTextInput *mockView =
      [[EnrichedMarkdownTextInput alloc] initWithFrame:CGRectMake(20000, 20000, width, 1000)];

  [mockView.editSession enterPhase:ENRMEditPhaseImporting];

  const auto props = this->getProps();
  [mockView updateProps:props oldProps:nullptr];

  return mockView;
}

Size EnrichedMarkdownTextInputShadowNode::measureContent(const LayoutContext &layoutContext,
                                                         const LayoutConstraints &layoutConstraints) const
{
  CGFloat maxWidth = layoutConstraints.maximumSize.width;

  RCTInternalGenericWeakWrapper *weakWrapper =
      (RCTInternalGenericWeakWrapper *)unwrapManagedObject(getStateData().getComponentViewRef());
  EnrichedMarkdownTextInput *view = weakWrapper ? (EnrichedMarkdownTextInput *)weakWrapper.object : nil;

  auto clamp = [layoutConstraints](CGSize size) {
    Float width = std::max((Float)size.width, layoutConstraints.minimumSize.width);
    width = std::min(width, layoutConstraints.maximumSize.width);
    Float height = std::max((Float)size.height, layoutConstraints.minimumSize.height);
    if (std::isfinite(layoutConstraints.maximumSize.height)) {
      height = std::min(height, layoutConstraints.maximumSize.height);
    }
    return Size{width, height};
  };
  const Float maxHeight = layoutConstraints.maximumSize.height;

  if ([NSThread isMainThread]) {
    CGSize size = view ? [view measureSize:maxWidth] : [setupMockInputView_(maxWidth) measureSize:maxWidth];
    Size clamped = clamp(size);
    [view didMeasureWithMaxHeight:maxHeight measuredHeight:clamped.height];
    return clamped;
  }

  // BUDOPS patch (055, the same deadlock as react-native-enriched-html #848): layout runs off the main thread while it
  // holds the shadow tree lock, and the main thread may be waiting for that lock (a ScrollView or a screen committing
  // its state). Waiting for the main thread here without a limit freezes the app, so the measurement goes to the main
  // thread asynchronously and is awaited for at most 100 ms. On a timeout the last laid-out size stands, and the view
  // asks for a new measurement once the main thread has measured.
  ENRMPatchMeasureBox *box = [ENRMPatchMeasureBox new];
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  const Props::Shared props = this->getProps();
  dispatch_async(dispatch_get_main_queue(), ^{
    CGSize size;
    if (view) {
      size = [view measureSize:maxWidth];
    } else {
      EnrichedMarkdownTextInput *mockView =
          [[EnrichedMarkdownTextInput alloc] initWithFrame:CGRectMake(20000, 20000, maxWidth, 1000)];
      [mockView.editSession enterPhase:ENRMEditPhaseImporting];
      [mockView updateProps:props oldProps:nullptr];
      size = [mockView measureSize:maxWidth];
    }
    BOOL late;
    @synchronized(box) {
      box.size = size;
      box.measured = YES;
      late = box.abandoned;
    }
    if (late && view) {
      [view requestHeightUpdate];
    } else {
      dispatch_semaphore_signal(done);
    }
  });

  if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC)) == 0) {
    CGSize size;
    @synchronized(box) {
      size = box.size;
    }
    Size clamped = clamp(size);
    dispatch_async(dispatch_get_main_queue(), ^{
      [view didMeasureWithMaxHeight:maxHeight measuredHeight:clamped.height];
    });
    return clamped;
  }

  BOOL measuredMeanwhile;
  CGSize size;
  @synchronized(box) {
    box.abandoned = YES;
    measuredMeanwhile = box.measured;
    size = box.size;
  }
  if (measuredMeanwhile) {
    return clamp(size);
  }
  const auto previous = getLayoutMetrics().frame.size;
  return clamp(CGSizeMake(maxWidth, previous.height));
}

} // namespace facebook::react
