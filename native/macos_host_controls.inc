#import "host_controls.h"

@interface MoxiControlGroup : NSObject
@property(nonatomic, weak) NSView *canvas;
@property(nonatomic, strong)
    NSMutableDictionary<NSNumber *, NSView *> *controls;
@property(nonatomic, strong) NSMutableArray<NSView *> *mounted;
@property(nonatomic) MoxiControlAction action;
@property(nonatomic) void *context;
@end
@implementation MoxiControlGroup
- (void)activate:(NSControl *)sender {
  if (self.action)
    self.action(self.context, (int)sender.tag, sender.doubleValue);
}
@end

static MoxiControlGroup *moxi_controls_group(void *group) {
  return (__bridge MoxiControlGroup *)group;
}
static NSView *moxi_control(void *group, int controlID) {
  return moxi_controls_group(group).controls[@(controlID)];
}
static void moxi_mount(void *handle, int controlID, NSView *view,
                       NSView *container) {
  MoxiControlGroup *group = moxi_controls_group(handle);
  group.controls[@(controlID)] = view;
  [group.canvas addSubview:container];
  [group.mounted addObject:container];
}
void *moxi_controls_create(MoxiControlAction action, void *context) {
  MoxiControlGroup *group = [MoxiControlGroup new];
  group.canvas = moxi_canvas;
  group.controls = [NSMutableDictionary new];
  group.mounted = [NSMutableArray new];
  group.action = action;
  group.context = context;
  return (__bridge_retained void *)group;
}
void moxi_controls_destroy(void *handle) {
  MoxiControlGroup *group = (__bridge_transfer MoxiControlGroup *)handle;
  group.action = NULL;
  for (NSView *view in group.mounted)
    [view removeFromSuperview];
}
void moxi_controls_button(void *handle, int controlID, const char *title,
                          float x, float y, float width, const char *key) {
  NSButton *button = [NSButton buttonWithTitle:@(title)
                                        target:moxi_controls_group(handle)
                                        action:@selector(activate:)];
  button.tag = controlID;
  [button sizeToFit];
  if (width > 0)
    [button setFrameSize:NSMakeSize(width, button.frame.size.height)];
  [button setFrameOrigin:NSMakePoint(x, y)];
  if (key && *key) {
    button.keyEquivalent = @(key);
    button.keyEquivalentModifierMask = NSEventModifierFlagCommand;
  }
  moxi_mount(handle, controlID, button, button);
}
void moxi_controls_slider(void *handle, int controlID, const char *label,
                          float x, float y, float width, float height) {
  NSSlider *slider = [NSSlider sliderWithValue:0
                                      minValue:0
                                      maxValue:1
                                        target:moxi_controls_group(handle)
                                        action:@selector(activate:)];
  slider.tag = controlID;
  slider.frame = NSMakeRect(x, y, width, height);
  [slider setAccessibilityLabel:@(label)];
  moxi_mount(handle, controlID, slider, slider);
}
void moxi_controls_document(void *handle, int controlID, const char *label,
                            float x, float y, float width, float height,
                            int scroll) {
  NSRect frame = NSMakeRect(x, y, width, height);
  NSTextView *text = [[NSTextView alloc] initWithFrame:frame];
  text.editable = NO;
  text.selectable = YES;
  text.font = [NSFont systemFontOfSize:14];
  [text setAccessibilityLabel:@(label)];
  if (scroll) {
    NSScrollView *pane = [[NSScrollView alloc] initWithFrame:frame];
    pane.hasVerticalScroller = YES;
    text.frame = pane.contentView.bounds;
    pane.documentView = text;
    moxi_mount(handle, controlID, text, pane);
  } else {
    moxi_mount(handle, controlID, text, text);
  }
}
void moxi_controls_title(void *group, int controlID, const char *title) {
  [(NSButton *)moxi_control(group, controlID) setTitle:@(title)];
}
void moxi_controls_enable(void *group, int controlID, int enabled) {
  [(NSControl *)moxi_control(group, controlID) setEnabled:enabled != 0];
}
void moxi_controls_range(void *group, int controlID, double maximum,
                         double current, int continuous) {
  NSSlider *slider = (NSSlider *)moxi_control(group, controlID);
  slider.maxValue = maximum;
  slider.doubleValue = current;
  slider.continuous = continuous != 0;
}
void moxi_controls_show_text(void *group, int controlID, const char *value) {
  NSTextView *view = (NSTextView *)moxi_control(group, controlID);
  if (![view.string isEqualToString:@(value)])
    view.string = @(value);
}
void moxi_controls_select(void *group, int controlID, int start, int end,
                          int focus) {
  NSTextView *view = (NSTextView *)moxi_control(group, controlID);
  if (focus)
    [view.window makeFirstResponder:view];
  NSUInteger a = moxi_utf16_index_for_codepoint(view.string, start);
  NSUInteger b = moxi_utf16_index_for_codepoint(view.string, end);
  view.selectedRange = NSMakeRange(a, MAX(a, b) - a);
}
void moxi_controls_selection(void *group, int controlID, int *start, int *end) {
  NSTextView *view = (NSTextView *)moxi_control(group, controlID);
  if (start)
    *start = moxi_codepoint_index_for_utf16(view.string,
                                            view.selectedRange.location);
  if (end)
    *end = moxi_codepoint_index_for_utf16(view.string,
                                          NSMaxRange(view.selectedRange));
}
void moxi_controls_scroll_line(void *group, int controlID, int line) {
  NSTextView *view = (NSTextView *)moxi_control(group, controlID);
  NSUInteger offset = 0;
  for (int i = 0; i <= line && offset < view.string.length; ++i) {
    NSRange range = [view.string lineRangeForRange:NSMakeRange(offset, 0)];
    if (i == line)
      [view scrollRangeToVisible:range];
    offset = NSMaxRange(range);
  }
}
float moxi_controls_pixel_scale(void *group) {
  return (float)moxi_controls_group(group).canvas.window.backingScaleFactor;
}

int moxi_controls_dark_appearance(void *group) {
  NSAppearance *appearance =
      moxi_controls_group(group).canvas.effectiveAppearance;
  NSString *name = [appearance bestMatchFromAppearancesWithNames:@[
    NSAppearanceNameAqua, NSAppearanceNameDarkAqua
  ]];
  return [name isEqualToString:NSAppearanceNameDarkAqua];
}
